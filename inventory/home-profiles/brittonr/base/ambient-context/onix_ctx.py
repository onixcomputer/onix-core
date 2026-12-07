"""onix-ctx: collect live local context (window, clipboard, git, mneme) quickly.

Each probe runs concurrently under its own timeout so the whole collection
stays well under 500 ms unless mneme recall is slow (hard cap 2 s).
"""

import argparse
import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

import mneme_bridge

PROBE_TIMEOUT_SECS = 0.4
CLIPBOARD_MAX_BYTES = 4096
STATUS_MAX_LINES = 40

# Anything resembling a credential suppresses the whole clipboard snippet.
SECRET_PATTERNS = [
    ("private-key", re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")),
    ("age-secret-key", re.compile(r"AGE-SECRET-KEY-1[0-9A-Z]{20,}")),
    ("github-token", re.compile(r"\b(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})")),
    ("api-key", re.compile(r"\b(sk-[A-Za-z0-9_-]{16,}|sk_live_[A-Za-z0-9]{16,}|xox[abprs]-[A-Za-z0-9-]{10,})")),
    ("aws-key", re.compile(r"\b(AKIA|ASIA)[A-Z0-9]{16}\b")),
    ("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}")),
    ("assignment", re.compile(r"(?i)\b(password|passwd|secret|token|api[_-]?key|bearer)\b\s*[:=]\s*\S{6,}")),
    ("bearer-header", re.compile(r"(?i)authorization:\s*bearer\s+\S{8,}")),
]

# Long mixed-case alphanumeric runs (base64 keys); lowercase hex/base32 such as
# git hashes and Nix store hashes have no uppercase and are kept.
TOKEN_RUN = re.compile(r"[A-Za-z0-9+/_=-]{40,}")


def run(argv, cwd=None, timeout=PROBE_TIMEOUT_SECS):
    """Run a probe; return stdout or None on absence, failure, or timeout."""
    if shutil.which(argv[0]) is None:
        return None
    try:
        proc = subprocess.run(argv, cwd=cwd, capture_output=True, timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if proc.returncode != 0:
        return None
    return proc.stdout.decode("utf-8", errors="replace")


def probe_window():
    if sys.platform == "darwin":
        script = ('tell application "System Events" to set p to first application process '
                  'whose frontmost is true\n'
                  'set n to name of p\n'
                  'set t to ""\n'
                  'try\n'
                  'tell p to set t to name of front window\n'
                  'end try\n'
                  'return n & linefeed & t')
        out = run(["osascript", "-e", script])
        if out is None:
            return {"status": "unavailable"}
        app, _, title = out.rstrip("\n").partition("\n")
        return {"status": "ok", "app": app, "title": title}
    if os.environ.get("NIRI_SOCKET"):
        out = run(["niri", "msg", "-j", "focused-window"])
        if out:
            try:
                window = json.loads(out) or {}
            except ValueError:
                window = {}
            if window:
                return {"status": "ok", "app": window.get("app_id") or "",
                        "title": window.get("title") or "", "pid": window.get("pid")}
    return {"status": "unavailable"}


def redaction_reason(text):
    for name, pattern in SECRET_PATTERNS:
        if pattern.search(text):
            return name
    for run_match in TOKEN_RUN.finditer(text):
        token = run_match.group(0)
        if re.search(r"[A-Z]", token) and re.search(r"[a-z]", token) and re.search(r"[0-9]", token):
            return "high-entropy"
    return None


def probe_clipboard():
    if sys.platform == "darwin":
        raw = run(["pbpaste"])
    elif os.environ.get("WAYLAND_DISPLAY"):
        raw = run(["wl-paste", "--no-newline", "--type", "text"])
    else:
        raw = None
    if raw is None:
        return {"status": "unavailable"}
    reason = redaction_reason(raw)
    if reason:
        return {"status": "redacted", "reason": reason, "bytes": len(raw.encode())}
    encoded = raw.encode("utf-8")
    truncated = len(encoded) > CLIPBOARD_MAX_BYTES
    text = encoded[:CLIPBOARD_MAX_BYTES].decode("utf-8", errors="ignore")
    return {"status": "ok", "text": text, "truncated": truncated}


def resolve_repo(project):
    """Return a git work tree for --project (under ~/git) or for the cwd."""
    candidates = []
    if project:
        git_home = Path(os.environ.get("ONIX_GIT_HOME") or Path.home() / "git")
        candidates += [git_home / project]
        if git_home.is_dir():
            candidates += sorted(p / project for p in git_home.iterdir() if p.is_dir())
    else:
        candidates.append(Path.cwd())
    for candidate in candidates:
        if candidate.is_dir():
            top = run(["git", "-C", str(candidate), "rev-parse", "--show-toplevel"])
            if top:
                return Path(top.strip())
    return None


def probe_git(repo):
    if repo is None:
        return {"status": "unavailable"}
    root = str(repo)
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        branch = pool.submit(run, ["git", "-C", root, "rev-parse", "--abbrev-ref", "HEAD"])
        status = pool.submit(run, ["git", "-C", root, "status", "--short", "--untracked-files=normal"])
        log = pool.submit(run, ["git", "-C", root, "log", "-3", "--format=%h %s"])
        branch_out, status_out, log_out = branch.result(), status.result(), log.result()
    status_lines = (status_out or "").splitlines()
    return {
        "status": "ok",
        "root": root,
        "branch": (branch_out or "").strip(),
        "changes": status_lines[:STATUS_MAX_LINES],
        "changes_truncated": len(status_lines) > STATUS_MAX_LINES,
        "recent_commits": (log_out or "").splitlines(),
    }


def collect(project=None, query=None):
    started = time.monotonic()
    repo = resolve_repo(project)
    project_name = project or (repo.name if repo else None)
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        window = pool.submit(probe_window)
        clipboard = pool.submit(probe_clipboard)
        git = pool.submit(probe_git, repo)
        recall = None
        if project_name:
            recall = pool.submit(mneme_bridge.recall,
                                 mneme_bridge.project_scope(project_name),
                                 query or project_name)
        context = {
            "schema_version": 1,
            "collected_at": mneme_bridge.rfc3339(mneme_bridge.utc_now()),
            "host": os.uname().nodename,
            "platform": sys.platform,
            "cwd": os.getcwd(),
            "project": project_name,
            "window": window.result(),
            "clipboard": clipboard.result(),
            "git": git.result(),
            "mneme": recall.result() if recall else {"status": "skipped", "reason": "no project", "hits": []},
        }
    context["elapsed_ms"] = int((time.monotonic() - started) * 1000)
    return context


def render_text(ctx):
    lines = [f"host: {ctx['host']} ({ctx['platform']})  cwd: {ctx['cwd']}"]
    window = ctx["window"]
    if window["status"] == "ok":
        lines.append(f"window: {window['app']} — {window['title']}")
    git = ctx["git"]
    if git["status"] == "ok":
        lines.append(f"repo: {git['root']} [{git['branch']}] {len(git['changes'])} changed")
        lines += [f"  {c}" for c in git["recent_commits"]]
    clip = ctx["clipboard"]
    if clip["status"] == "ok":
        lines.append(f"clipboard: {clip['text'][:200]!r}")
    elif clip["status"] == "redacted":
        lines.append(f"clipboard: <redacted: {clip['reason']}>")
    recall = ctx["mneme"]
    lines.append(f"mneme: {recall['status']} {recall.get('reason', '')}".rstrip())
    lines += [f"  - {hit['text'][:160]}" for hit in recall.get("hits", [])]
    lines.append(f"elapsed: {ctx['elapsed_ms']} ms")
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(prog="onix-ctx", description=__doc__.splitlines()[0])
    parser.add_argument("--json", action="store_true", help="emit the context envelope as JSON")
    parser.add_argument("--project", help="project name; repo resolved under ~/git")
    parser.add_argument("--query", help="mneme recall query (default: project name)")
    args = parser.parse_args(argv)
    ctx = collect(args.project, args.query)
    print(json.dumps(ctx, indent=2, sort_keys=True) if args.json else render_text(ctx))
    return 0


if __name__ == "__main__":
    sys.exit(main())
