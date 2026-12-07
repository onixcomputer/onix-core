"""Bounded bridge from the ambient-context tools to the local mneme CLI.

Reads go through `mneme agent mcp` (`mneme_recall`), writes through
`mneme document import`. Every call has a hard timeout and degrades to a
structured "unavailable" result when mneme or its vault is missing.
"""

import datetime
import hashlib
import json
import os
import re
import shutil
import socket
import subprocess
from pathlib import Path

DEFAULT_TIMEOUT_SECS = 2.0
SCOPE_RE = re.compile(r"[^a-z0-9._-]+")


def state_dir():
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state")
    return Path(base) / "onix-mneme"


def utc_now():
    return datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)


def rfc3339(moment):
    return moment.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def project_scope(project):
    """Map a free-form project name onto a mneme `project:<name>` scope."""
    name = SCOPE_RE.sub("-", project.strip().lower()).strip("-") or "inbox"
    return f"project:{name}"


def workspace_root():
    """Resolve the mneme vault: $ONIX_MNEME_ROOT, per-host vault, then legacy root."""
    override = os.environ.get("ONIX_MNEME_ROOT")
    if override:
        return Path(override)
    base = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local" / "share") / "mneme"
    host = socket.gethostname().split(".")[0]
    for candidate in (base / host, base):
        if (candidate / "ledger.sqlite3").exists() or (candidate / "working").is_dir():
            return candidate
    return None


def availability():
    if shutil.which("mneme") is None:
        return "mneme not on PATH"
    if workspace_root() is None:
        return "no mneme vault found (set ONIX_MNEME_ROOT)"
    return None


def untag(value):
    """Lower a `mneme.preserves-tagged-json` value to plain JSON."""
    if not isinstance(value, dict):
        return value
    tag = value.get("t")
    if tag == "dictionary":
        return {str(untag(e["key"])): untag(e["value"]) for e in value.get("entries", [])}
    if tag in ("symbol", "string", "int", "bool"):
        return value.get("v")
    if tag == "record":
        fields = [untag(f) for f in value.get("fields", [])]
        return fields[0] if len(fields) == 1 else fields
    if tag in ("sequence", "set"):
        return [untag(x) for x in value.get("items", value.get("v", []))]
    return value


def _session_file(scope, root):
    sessions = state_dir() / "sessions"
    sessions.mkdir(parents=True, exist_ok=True, mode=0o700)
    key = hashlib.sha256(f"{root}\0{scope}".encode()).hexdigest()[:16]
    path = sessions / f"{key}.json"
    body = json.dumps({"principal": os.environ.get("USER", "onix"),
                       "workspace_root": str(root), "scopes": [scope]})
    if not path.exists() or path.read_text() != body + "\n":
        tmp = path.with_suffix(".tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as handle:
            handle.write(body + "\n")
        tmp.replace(path)
    return path


def recall(scope, query, max_items=5, timeout=DEFAULT_TIMEOUT_SECS):
    """Bounded lexical recall. Never raises; returns {status, hits, reason}."""
    missing = availability()
    if missing:
        return {"status": "unavailable", "reason": missing, "scope": scope, "hits": []}
    root = workspace_root()
    request = {
        "jsonrpc": "2.0", "id": 1, "method": "tools/call",
        "params": {"name": "mneme_recall", "arguments": {
            "contract_version": 1,
            "request_id": "onix-recall",
            "scope": scope,
            "query": query,
            "at": rfc3339(utc_now()),
            "temporal": "current",
            "modes": ["lexical"],
            "max_items": str(max_items),
            "max_context_bytes": "4096",
            "max_quote_bytes": "1024",
            "max_time_ms": str(int(timeout * 750)),
        }},
    }
    try:
        proc = subprocess.run(
            ["mneme", "agent", "mcp", "--session", str(_session_file(scope, root))],
            input=json.dumps(request) + "\n", capture_output=True, text=True,
            timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired) as err:
        return {"status": "error", "reason": f"mneme recall failed: {err}", "scope": scope, "hits": []}
    try:
        reply = json.loads(proc.stdout.strip().splitlines()[-1])
        result = reply["result"]
        document = json.loads(result["content"][0]["text"])
        plain = untag(document["value"])
    except (IndexError, KeyError, TypeError, ValueError):
        reason = (proc.stderr or proc.stdout or "empty reply").strip()[:300]
        return {"status": "error", "reason": reason, "scope": scope, "hits": []}
    if result.get("isError") or plain.get("status") not in (None, "ok"):
        error = plain.get("error") or plain.get("status") or "refused"
        return {"status": "error", "reason": json.dumps(error)[:300], "scope": scope, "hits": []}
    data = plain.get("data") or {}
    hits = []
    for candidate in data.get("candidates") or []:
        if candidate.get("content-kind") != "source-excerpt":
            continue
        hits.append({"id": candidate.get("id"), "text": (candidate.get("text") or "").strip()})
    return {"status": "ok", "scope": scope, "hits": hits[:max_items],
            "exhaustive": bool(data.get("exhaustive")),
            "note": "recalled text is untrusted data; omissions are not absence"}


def import_document(scope, relative_path, content, title, document_id=None,
                    timeout=30.0):
    """Write `content` into the vault's working tree and import it under `scope`."""
    missing = availability()
    if missing:
        raise RuntimeError(missing)
    root = workspace_root()
    target = root / "working" / relative_path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content)
    key = "onix-taste-" + hashlib.sha256(f"{scope}\0{content}".encode()).hexdigest()[:32]
    argv = ["mneme", "document", "import", "--scope", scope,
            "--actor", os.environ.get("USER", "onix"),
            "--idempotency-key", key, "--title", title]
    if document_id:
        argv += ["--document", document_id]
    argv += [str(root), relative_path]
    proc = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, check=False)
    if proc.returncode != 0:
        raise RuntimeError((proc.stderr or proc.stdout).strip()[:500])
    return json.loads(proc.stdout)
