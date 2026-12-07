"""sketch-compile: turn a captured pen sketch into a staged Cairn change.

Subcommands (each reads the previous stage's JSON on stdin with ``-``):

  compile  sketch + intent -> Cairn change scaffold, optional Lattice DAG,
           and a reviewable change.diff; prints the compile result JSON
  card     compile result -> Decision Card in ~/.local/state/onix-deck/cards
  run      compile + card in one process
  promote  verify the pinned digest of a staged session, then apply its
           change.diff to a fresh worktree of the target repository

The vision model is any OpenAI-compatible chat completions endpoint
($ONIX_VISION_URL, default http://127.0.0.1:8080/v1/chat/completions).
Only loopback origins are allowed by default; pass --allow-remote or set
ONIX_VISION_ALLOW_REMOTE=1 to permit external image transfer.
--dry-run (or ONIX_SKETCH_DRY_RUN=1) never touches the network and derives
the plan from a deterministic template over the intent text and the image.

Python 3 standard library only.
"""

import argparse
import base64
import datetime
import hashlib
import hmac
import json
import os
import re
import secrets
import shlex
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

SCHEMA_VERSION = 1
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
MAX_IMAGE_BYTES = 20 * 1024 * 1024
DEFAULT_PROJECT = "onixcomputer/onix-core"
DEFAULT_URL = "http://127.0.0.1:8080/v1/chat/completions"
DEFAULT_MODEL = "local-vision"
DEFAULT_TIMEOUT = 180
SLUG_MAX = 48

SESSION_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{2,63}$")
CARD_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{2,71}$")
PROJECT_PART_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")
SLUG_RE = re.compile(r"^[a-z][a-z0-9-]{0,47}$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
GIT_REV_RE = re.compile(r"^[0-9a-f]{40}$")
LOCAL_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})

REQ_ID = re.compile(r"r\[[^\]]*\]")
TASK_MARKERS = re.compile(r"^(?:\[[^\]]*\]\s*)+")
METADATA = {
    "workflow_profile": {
        "id": "spec-driven",
        "source": "change_create",
        "version": 1,
    }
}

SYSTEM_PROMPT = """\
You turn a hand-drawn engineering sketch (architecture diagram, UI mockup,
pipeline, state machine, annotated paper figure) plus an optional spoken or
typed intent into a Cairn change plan for a software repository.

Answer with ONE JSON object and nothing else. Schema (all keys required):
{
  "title": "imperative change title, <= 72 chars",
  "change_name": "kebab-case-slug, <= 48 chars",
  "capability": "kebab-case capability name for the spec",
  "summary": ["1-4 short bullets for a reviewer"],
  "why": "problem statement paragraph",
  "what_changes": ["concrete change bullets"],
  "impact": {"files": ["likely paths"], "risk": "main risk",
             "non_goals": ["explicit non-goals"]},
  "context": "what the sketch shows, read back in words",
  "decisions": [{"title": "...", "choice": "...", "rationale": "..."}],
  "risks": ["..."],
  "tasks": ["ordered implementation and verification steps"],
  "requirements": [{"name": "...",
                    "statement": "normative sentence using MUST",
                    "scenarios": [{"name": "...", "given": "...",
                                   "when": "...", "then": "..."}]}],
  "pipeline": [{"label": "stage name", "description": "what this stage does"}]
}
"pipeline" lists the stages, in order, only when the sketch describes a
multi-stage pipeline or workflow; otherwise use []. Never invent file
contents you cannot see; say what is uncertain in "risks".
"""


class SketchError(Exception):
    """A user-facing failure; printed without a traceback."""


# --------------------------------------------------------------------------
# Validation and path containment helpers


def now_rfc3339():
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    return now.isoformat().replace("+00:00", "Z")


def parse_rfc3339(value):
    if not isinstance(value, str) or not value.strip():
        return None
    text = value.strip()
    try:
        dt = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return None
    if dt.tzinfo is None:
        return None
    return text


def new_sketch_id():
    stamp = datetime.datetime.now(datetime.timezone.utc)
    return stamp.strftime("%Y%m%dT%H%M%SZ") + "-" + secrets.token_hex(2)


def validate_session_id(value):
    if (
        not isinstance(value, str)
        or not SESSION_ID_RE.fullmatch(value)
        or ".." in value
        or "/" in value
        or "\\" in value
        or "\x00" in value
    ):
        raise SketchError(f"invalid session_id {value!r}")
    return value


def validate_card_id(value):
    if (
        not isinstance(value, str)
        or not CARD_ID_RE.fullmatch(value)
        or ".." in value
        or "/" in value
        or "\\" in value
        or "\x00" in value
    ):
        raise SketchError(f"invalid card_id {value!r}")
    return value


def validate_project_slug(value):
    if not isinstance(value, str):
        raise SketchError(f"invalid project {value!r}: expected org/repo")
    name = value.strip()
    parts = name.split("/")
    if len(parts) != 2:
        raise SketchError(f"invalid project {value!r}: expected org/repo")
    org, repo = parts
    for part in (org, repo):
        if (
            not PROJECT_PART_RE.fullmatch(part)
            or ".." in part
            or "\x00" in part
        ):
            raise SketchError(f"invalid project {value!r}: expected org/repo")
    return f"{org}/{repo}"


def validate_slug(value, label="slug"):
    if not isinstance(value, str) or not SLUG_RE.fullmatch(value):
        raise SketchError(f"invalid {label} {value!r}")
    return value


def validate_sha256(value, label="sha256"):
    if not isinstance(value, str) or not SHA256_RE.fullmatch(value):
        raise SketchError(f"invalid {label} {value!r}: expected 64-char hex sha256")
    return value


def state_root():
    explicit = os.environ.get("ONIX_SKETCH_STATE")
    if explicit:
        return Path(explicit)
    xdg = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(xdg) / "onix-sketch"


def sessions_root():
    return state_root() / "sessions"


def cards_root():
    explicit = os.environ.get("ONIX_DECK_CARDS")
    if explicit:
        return Path(explicit)
    xdg = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(xdg) / "onix-deck" / "cards"


def worktree_root():
    root = os.environ.get("ONIX_WORKTREE_ROOT") or str(
        Path.home() / ".local/state/worktrees"
    )
    return Path(root).expanduser()


def reject_symlink(path, label=None):
    if path.is_symlink():
        desc = label or str(path)
        raise SketchError(f"refusing symlink {desc}")


def ensure_owned_dir(root, *parts, create=False, mode=0o700):
    """Ensure ``root / parts`` exists (if create=True), has no symlinks at or
    beneath ``root``, and stays canonically contained inside ``root``."""
    reject_symlink(root, f"root {root}")
    if create:
        root.mkdir(parents=True, exist_ok=True, mode=mode)
        try:
            os.chmod(root, mode)
        except OSError:
            pass
    if not root.exists():
        raise SketchError(f"directory does not exist: {root}")
    reject_symlink(root, f"root {root}")
    if not root.is_dir():
        raise SketchError(f"not a directory: {root}")

    root_real = os.path.realpath(root)
    current = root
    for part in parts:
        if (
            not isinstance(part, str)
            or not part
            or part in (".", "..")
            or "/" in part
            or "\\" in part
            or "\x00" in part
        ):
            raise SketchError(f"invalid path component {part!r}")
        current = current / part
        reject_symlink(current)
        if create:
            current.mkdir(exist_ok=True, mode=mode)
            try:
                os.chmod(current, mode)
            except OSError:
                pass
        if not current.exists():
            raise SketchError(f"directory does not exist: {current}")
        reject_symlink(current)
        if not current.is_dir():
            raise SketchError(f"not a directory: {current}")
        cur_real = os.path.realpath(current)
        if os.path.commonpath([root_real, cur_real]) != root_real or cur_real == root_real:
            raise SketchError(f"path {current} escaped owned root {root}")
    return current


def derive_session_dir(session_id, create=False):
    sid = validate_session_id(session_id)
    return ensure_owned_dir(state_root(), "sessions", sid, create=create, mode=0o700)


def ensure_cards_dir(create=False):
    return ensure_owned_dir(cards_root(), create=create, mode=0o700)


def ensure_contained_path(base_dir, rel_parts, must_exist=False, expect_dir=False):
    """Resolve ``base_dir / rel_parts`` while rejecting symlinks and escapes."""
    reject_symlink(base_dir)
    if not base_dir.is_dir():
        raise SketchError(f"not a directory: {base_dir}")
    base_real = os.path.realpath(base_dir)
    current = base_dir
    for part in rel_parts:
        if (
            not isinstance(part, str)
            or not part
            or part in (".", "..")
            or "/" in part
            or "\\" in part
            or "\x00" in part
        ):
            raise SketchError(f"invalid relative path component {part!r}")
        current = current / part
        reject_symlink(current)
    cur_real = os.path.realpath(current)
    if os.path.commonpath([base_real, cur_real]) != base_real or cur_real == base_real:
        raise SketchError(f"path {current} escaped {base_dir}")
    if must_exist:
        if not current.exists():
            raise SketchError(f"missing required path: {current}")
        reject_symlink(current)
        if expect_dir:
            if not current.is_dir():
                raise SketchError(f"expected directory: {current}")
        else:
            st = current.lstat()
            if not stat.S_ISREG(st.st_mode):
                raise SketchError(f"expected regular file: {current}")
    return current


def verify_exact_path(candidate_str, expected_path, label):
    """Reject symlinks and require ``candidate_str`` to resolve to ``expected_path``."""
    if not isinstance(candidate_str, str) or not candidate_str.strip():
        raise SketchError(f"invalid {label} {candidate_str!r}")
    candidate = Path(candidate_str)
    reject_symlink(candidate, f"{label} {candidate}")
    # Also reject symlinked parent components relative to the expected parent.
    expected_real = os.path.realpath(expected_path)
    cand_real = os.path.realpath(candidate)
    if cand_real != expected_real:
        raise SketchError(
            f"{label} {candidate_str!r} is outside owned path {expected_path}"
        )


def env_flag(name):
    return os.environ.get(name, "").strip().lower() in ("1", "true", "yes")


def shorten(text, limit):
    """Cut ``text`` to ``limit`` characters at a word boundary."""
    if len(text) <= limit:
        return text
    cut = text[:limit + 1].rsplit(" ", 1)[0] if " " in text[:limit] else ""
    return (cut or text[:limit]).rstrip(" ,;:-")


def slugify(text, fallback, limit=SLUG_MAX):
    ascii_text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore")
    slug = re.sub(r"[^a-z0-9]+", "-", ascii_text.decode().lower()).strip("-")
    if len(slug) > limit:
        cut = slug[:limit + 1].rsplit("-", 1)[0]
        slug = (cut if "-" in slug[:limit] else slug[:limit]).strip("-")
    if not slug or not slug[0].isalpha():
        slug = fallback
    return slug


def clean_text(value, default=""):
    if isinstance(value, str):
        text = " ".join(value.split())
        return text or default
    return default


def clean_list(value, default=None, limit=None):
    items = []
    if isinstance(value, list):
        for entry in value:
            text = clean_text(entry)
            if text:
                items.append(text)
    if not items:
        items = list(default or [])
    return items[:limit] if limit else items


def read_json_arg(arg):
    """Read a JSON object from a path, or stdin for ``-``."""
    try:
        if arg == "-":
            raw = sys.stdin.read()
        else:
            p = Path(arg)
            reject_symlink(p)
            st = p.lstat()
            if not stat.S_ISREG(st.st_mode):
                raise SketchError(f"{arg}: not a regular file")
            raw = p.read_text(encoding="utf-8")
    except OSError as error:
        raise SketchError(f"cannot read {arg}: {error}") from error
    raw = raw.strip()
    if not raw:
        raise SketchError(f"{arg}: empty input, expected a JSON object")
    try:
        value = json.loads(raw.splitlines()[-1] if arg == "-" else raw)
    except json.JSONDecodeError:
        try:
            value = json.loads(raw)
        except json.JSONDecodeError as error:
            raise SketchError(f"{arg}: invalid JSON: {error}") from error
    if not isinstance(value, dict):
        raise SketchError(f"{arg}: expected a JSON object")
    return value


def write_atomic(path, content, base_dir=None, mode=0o600):
    """Write ``content`` (str or bytes) atomically with explicit 0600 mode,
    rejecting symlinks and verifying containment inside ``base_dir``."""
    if base_dir is not None:
        reject_symlink(base_dir)
        base_real = os.path.realpath(base_dir)
        rel = path.relative_to(base_dir)
        cur = base_dir
        for part in rel.parts[:-1]:
            cur = cur / part
            reject_symlink(cur)
            cur.mkdir(exist_ok=True, mode=0o700)
            reject_symlink(cur)
            cur_real = os.path.realpath(cur)
            if os.path.commonpath([base_real, cur_real]) != base_real:
                raise SketchError(f"directory {cur} escaped {base_dir}")
        reject_symlink(path)
        parent_real = os.path.realpath(path.parent)
        if os.path.commonpath([base_real, parent_real]) != base_real:
            raise SketchError(f"path {path} escaped {base_dir}")
    else:
        reject_symlink(path.parent)
        path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        reject_symlink(path)

    payload = content.encode("utf-8") if isinstance(content, str) else content
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "wb") as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        reject_symlink(path)
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


def safe_clear_change_dir(session):
    """Remove only the owned ``session / 'cairn-change'`` directory without
    following symlinks or calling shutil.rmtree on an arbitrary path."""
    target = session / "cairn-change"
    reject_symlink(target)
    if not target.exists():
        return
    if not target.is_dir():
        raise SketchError(f"expected directory at {target}")
    session_real = os.path.realpath(session)
    target_real = os.path.realpath(target)
    if (
        os.path.commonpath([session_real, target_real]) != session_real
        or target_real == session_real
    ):
        raise SketchError(f"change directory {target} escaped {session}")

    for root, dirs, files in os.walk(target, topdown=False, followlinks=False):
        root_path = Path(root)
        reject_symlink(root_path)
        for name in files:
            entry = root_path / name
            reject_symlink(entry)
            entry.unlink()
        for name in dirs:
            entry = root_path / name
            reject_symlink(entry)
            entry.rmdir()
    target.rmdir()


def emit(value):
    sys.stdout.write(json.dumps(value, separators=(",", ":")) + "\n")
    sys.stdout.flush()


# --------------------------------------------------------------------------
# Image and project handling


def png_metadata(path):
    """Verify the PNG size via lstat BEFORE reading bytes into memory."""
    reject_symlink(path, f"image {path}")
    try:
        st = path.lstat()
    except OSError as error:
        raise SketchError(f"cannot stat image {path}: {error}") from error
    if not stat.S_ISREG(st.st_mode):
        raise SketchError(f"{path}: not a regular file")
    if st.st_size > MAX_IMAGE_BYTES:
        raise SketchError(f"{path}: {st.st_size} bytes exceeds the 20 MiB cap")
    try:
        with open(path, "rb") as handle:
            data = handle.read(MAX_IMAGE_BYTES + 1)
    except OSError as error:
        raise SketchError(f"cannot read image {path}: {error}") from error
    if len(data) > MAX_IMAGE_BYTES:
        raise SketchError(f"{path}: {len(data)} bytes exceeds the 20 MiB cap")
    if (
        len(data) < 24
        or not data.startswith(PNG_SIGNATURE)
        or data[12:16] != b"IHDR"
    ):
        raise SketchError(f"{path}: not a PNG image")
    width, height = struct.unpack(">II", data[16:24])
    return data, {
        "width": width,
        "height": height,
        "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    }


def git_remote_slug(checkout):
    try:
        url = subprocess.run(
            ["git", "-C", str(checkout), "remote", "get-url", "origin"],
            check=True,
            capture_output=True,
            text=True,
            timeout=5,
        ).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None
    match = re.search(r"[:/]([^/:]+)/([^/]+?)(?:\.git)?/?$", url)
    return f"{match.group(1)}/{match.group(2)}" if match else None


def git_head_rev(checkout):
    try:
        rev = subprocess.run(
            ["git", "-C", str(checkout), "rev-parse", "--verify", "HEAD"],
            check=True,
            capture_output=True,
            text=True,
            timeout=5,
        ).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""
    return rev if GIT_REV_RE.fullmatch(rev) else ""


def git_root():
    return Path(os.environ.get("ONIX_SKETCH_GIT_ROOT") or Path.home() / "git")


def resolve_project(name):
    """Return ``org/repo`` for a project name, resolving bare repo names
    against the canonical checkouts under ~/git."""
    if not isinstance(name, str):
        raise SketchError("empty --project")
    name = name.strip().strip("/")
    if not name:
        raise SketchError("empty --project")
    if "/" in name:
        return validate_project_slug(name)
    if not PROJECT_PART_RE.fullmatch(name) or ".." in name:
        raise SketchError(f"--project {name!r}: expected org/repo")
    root = git_root()
    direct = root / name
    if not direct.is_symlink() and (direct / ".git").exists():
        slug = git_remote_slug(direct)
        if slug:
            return validate_project_slug(slug)
    if root.is_dir() and not root.is_symlink():
        for org_dir in sorted(root.iterdir()):
            if org_dir.is_symlink() or not org_dir.is_dir():
                continue
            cand = org_dir / name
            if not cand.is_symlink() and (cand / ".git").exists():
                slug = git_remote_slug(cand)
                if slug:
                    return validate_project_slug(slug)
                return validate_project_slug(f"{org_dir.name}/{name}")
    raise SketchError(
        f"--project {name!r}: no checkout under {root}; pass org/repo"
    )


def find_checkout(project):
    """The canonical checkout of ``org/repo``: ~/git/<org>/<repo>, or
    ~/git/<repo> when its origin remote matches ``org/repo``."""
    project = validate_project_slug(project)
    org, _, repo = project.partition("/")
    root = git_root()
    reject_symlink(root, f"git root {root}")
    nested, direct = root / org / repo, root / repo

    if not nested.is_symlink() and (nested / ".git").exists():
        slug = git_remote_slug(nested)
        if not slug or slug.lower() != project.lower():
            raise SketchError(
                f"canonical checkout {nested} has origin {slug!r}, expected {project!r}"
            )
        return nested

    if not direct.is_symlink() and (direct / ".git").exists():
        slug = git_remote_slug(direct)
        if slug and slug.lower() == project.lower():
            return direct
    raise SketchError(f"no canonical checkout of {project} under {root}")


def try_find_checkout(project):
    try:
        return find_checkout(project)
    except SketchError:
        return None


def planned_worktree(project, sketch_id):
    project = validate_project_slug(project)
    sid = validate_session_id(sketch_id)
    org, _, repo = project.partition("/")
    return str(worktree_root() / org / repo / f"sketch-{sid}")


# --------------------------------------------------------------------------
# Vision model


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise SketchError("vision endpoint attempted redirect; refused")


def validate_vision_url(url, allow_remote=False):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise SketchError(f"invalid vision URL scheme/host: {url!r}")
    if parsed.username or parsed.password:
        raise SketchError("vision URL must not contain embedded credentials")
    host = parsed.hostname.lower()
    origin = f"{parsed.scheme}://{parsed.netloc}"
    if host not in LOCAL_HOSTS and not allow_remote:
        raise SketchError(
            f"refusing remote vision origin {origin}; pass --allow-remote or "
            "set ONIX_VISION_ALLOW_REMOTE=1"
        )
    return origin


def vision_request(image_bytes, intent, project, args):
    url = args.url or os.environ.get("ONIX_VISION_URL") or DEFAULT_URL
    allow_remote = getattr(args, "allow_remote", False) or env_flag(
        "ONIX_VISION_ALLOW_REMOTE"
    )
    origin = validate_vision_url(url, allow_remote=allow_remote)
    model = args.model or os.environ.get("ONIX_VISION_MODEL") or DEFAULT_MODEL
    timeout = args.timeout or int(
        os.environ.get("ONIX_VISION_TIMEOUT") or DEFAULT_TIMEOUT
    )
    data_uri = "data:image/png;base64," + base64.b64encode(image_bytes).decode()
    user_text = (
        f"Target repository: {project}\n"
        f"Intent: {intent or '(none given; infer it from the sketch)'}"
    )
    body = {
        "model": model,
        "temperature": 0.2,
        "max_tokens": 4096,
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": user_text},
                    {"type": "image_url", "image_url": {"url": data_uri}},
                ],
            },
        ],
    }
    headers = {"Content-Type": "application/json"}
    api_key = os.environ.get("ONIX_VISION_API_KEY")
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    request = urllib.request.Request(
        url, data=json.dumps(body).encode(), headers=headers, method="POST"
    )
    opener = urllib.request.build_opener(_NoRedirectHandler())
    try:
        with opener.open(request, timeout=timeout) as response:
            payload = json.loads(response.read().decode())
    except SketchError:
        raise
    except urllib.error.HTTPError as error:
        try:
            error.read(4096)
        except OSError:
            pass
        raise SketchError(
            f"vision endpoint {origin}: HTTP {error.code} (response body redacted)"
        ) from None
    except (urllib.error.URLError, OSError, ValueError) as error:
        reason = getattr(error, "reason", None) or type(error).__name__
        raise SketchError(
            f"vision endpoint {origin}: request failed ({reason})"
        ) from None
    try:
        content = payload["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError) as error:
        raise SketchError(f"vision endpoint {origin}: no message content") from error
    if isinstance(content, list):
        content = "".join(
            part.get("text", "") for part in content if isinstance(part, dict)
        )
    return model, extract_json_object(str(content))


def extract_json_object(text):
    """Find the plan object in a model reply (fences, think blocks, prose)."""
    text = re.sub(r"<think>.*?</think>", "", text, flags=re.DOTALL)
    fenced = re.findall(r"```(?:json)?\s*(\{.*?\})\s*```", text, flags=re.DOTALL)
    decoder = json.JSONDecoder()
    for candidate in fenced + [text]:
        for match in re.finditer(r"\{", candidate):
            try:
                value, _ = decoder.raw_decode(candidate, match.start())
            except json.JSONDecodeError:
                continue
            if isinstance(value, dict) and ("title" in value or "tasks" in value):
                return value
    raise SketchError("vision model reply contained no JSON plan object")


# --------------------------------------------------------------------------
# Plans


def split_pipeline(intent):
    parts = re.split(r"\s*(?:->|→|=>|\bthen\b)\s*", intent, flags=re.IGNORECASE)
    stages = [clean_text(part).strip(" .,;") for part in parts]
    stages = [stage for stage in stages if stage]
    return stages if len(stages) >= 2 else []


def template_plan(intent, sketch_id, image_meta):
    """Deterministic plan used by --dry-run: no model, no network."""
    intent = clean_text(intent)
    dims = f"{image_meta['width']}x{image_meta['height']}"
    stages = split_pipeline(intent)
    if stages:
        title = "Pipeline: " + " → ".join(stages)
    else:
        title = re.split(r"(?<=[.!?])\s", intent, maxsplit=1)[0].rstrip(".")
    title = shorten(title, 72) or f"Sketch {sketch_id}"
    behavior = (
        f"the behavior the intent describes: “{intent.rstrip('.')}”"
        if intent else "the behavior drawn in the sketch"
    )
    stage_tasks = [f"Implement the `{stage}` stage" for stage in stages]
    return {
        "title": title,
        "change_name": "",
        "capability": "",
        "summary": [
            title,
            f"From a {dims} sketch ({image_meta['sha256'][:12]})",
            "Offline template plan: refine it before implementing",
        ],
        "why": intent
        or "A pen sketch captured on aspen3 describes this change; no intent "
        "was spoken or typed.",
        "what_changes": [f"Implement {behavior}."]
        + [f"Add the `{stage}` stage." for stage in stages],
        "impact": {
            "files": [],
            "risk": "The plan was not read from the sketch by a model; "
            "the affected files are unknown until the sketch is reviewed.",
            "non_goals": [],
        },
        "context": f"The sketch is a {dims} PNG retained as `sketch.png`.",
        "decisions": [{
            "title": "Follow the sketch",
            "choice": f"Build {behavior}, as drawn.",
            "rationale": "The sketch and its intent are the only "
            "specification so far.",
        }],
        "risks": ["The offline template cannot see the drawing itself."],
        "tasks": ["Review the sketch and intent; correct this proposal"]
        + (stage_tasks or [f"Implement {behavior}"])
        + ["Verify the change end to end"],
        "requirements": [{
            "name": "Sketched behavior",
            "statement": f"The system MUST provide {behavior}.",
            "scenarios": [{
                "name": "Sketched behavior is available",
                "given": "the change is implemented",
                "when": "the sketched flow is exercised",
                "then": "it behaves as the sketch describes",
            }],
        }],
        "pipeline": [
            {"label": stage, "description": f"Draft stage for {stage}"}
            for stage in stages
        ],
    }


def normalize_plan(raw, sketch_id):
    """Coerce a model or template plan into the complete schema."""
    fallback_slug = f"sketch-{sketch_id.lower()}"
    fallback_slug = re.sub(r"[^a-z0-9-]", "-", fallback_slug)[:SLUG_MAX].rstrip("-")
    title = shorten(clean_text(raw.get("title"), f"Sketch {sketch_id}"), 72)
    change_name = validate_slug(
        slugify(clean_text(raw.get("change_name")) or title, fallback_slug),
        "change_name",
    )
    capability = validate_slug(
        slugify(clean_text(raw.get("capability")) or change_name, change_name),
        "capability",
    )
    impact = raw.get("impact") if isinstance(raw.get("impact"), dict) else {}

    decisions = []
    for entry in raw.get("decisions") or []:
        if not isinstance(entry, dict):
            continue
        choice = clean_text(entry.get("choice"))
        if choice:
            decisions.append({
                "title": clean_text(entry.get("title"), "Approach"),
                "choice": choice,
                "rationale": clean_text(entry.get("rationale"),
                                        "Taken from the sketch."),
            })

    requirements = []
    for entry in raw.get("requirements") or []:
        if not isinstance(entry, dict):
            continue
        statement = clean_text(entry.get("statement"))
        if not statement:
            continue
        if not re.search(r"\b(MUST|SHALL)\b", statement):
            statement = f"The system MUST satisfy: {statement}"
        scenarios = []
        for scenario in entry.get("scenarios") or []:
            if not isinstance(scenario, dict):
                continue
            parts = [clean_text(scenario.get(k)) for k in ("given", "when", "then")]
            if all(parts):
                scenarios.append({
                    "name": clean_text(scenario.get("name"), "Behavior holds"),
                    "given": parts[0],
                    "when": parts[1],
                    "then": parts[2],
                })
        if not scenarios:
            scenarios = [{
                "name": "Requirement holds",
                "given": "the change is implemented",
                "when": "the behavior is exercised",
                "then": "the requirement is observed",
            }]
        requirements.append({
            "name": clean_text(entry.get("name"), title),
            "statement": statement,
            "scenarios": scenarios,
        })
    if not requirements:
        requirements = [{
            "name": title,
            "statement": f"The system MUST implement: {title}.",
            "scenarios": [{
                "name": "Requirement holds",
                "given": "the change is implemented",
                "when": "the behavior is exercised",
                "then": "the requirement is observed",
            }],
        }]
    # Cairn wants exactly one bare r[...] ID per requirement; tasks cite them.
    prefix = capability.replace("-", "_")
    seen = set()
    for requirement in requirements:
        requirement["statement"] = clean_text(
            REQ_ID.sub("", requirement["statement"]), requirement["statement"]
        )
        stem = slugify(requirement["name"], "requirement", limit=32)
        req_id, n = f"{prefix}.{stem.replace('-', '_')}", 1
        while req_id in seen:
            n += 1
            req_id = f"{prefix}.{stem.replace('-', '_')}_{n}"
        seen.add(req_id)
        requirement["id"] = req_id
    tasks = [
        clean_text(REQ_ID.sub("", TASK_MARKERS.sub("", task)))
        for task in clean_list(raw.get("tasks"), [title, "Verify the change"])
    ]

    # Pipeline entries carry inert descriptive labels/descriptions only;
    # raw LLM-supplied shell commands are never emitted as executable nodes.
    pipeline = []
    for entry in raw.get("pipeline") or []:
        if isinstance(entry, dict):
            label = clean_text(entry.get("label"))
            description = clean_text(entry.get("description"))
        else:
            label, description = clean_text(entry), ""
        if label:
            pipeline.append({
                "label": label[:64],
                "description": (description or f"Draft stage for {label}")[:160],
            })

    return {
        "title": title,
        "change_name": change_name,
        "capability": capability,
        "summary": clean_list(raw.get("summary"), [title], limit=4),
        "why": clean_text(raw.get("why"), title),
        "what_changes": clean_list(raw.get("what_changes"), [title]),
        "impact": {
            "files": clean_list(impact.get("files")),
            "risk": clean_text(impact.get("risk"), "Not assessed yet."),
            "non_goals": clean_list(impact.get("non_goals")),
        },
        "context": clean_text(raw.get("context"), "See `sketch.png`."),
        "decisions": decisions or [{
            "title": "Follow the sketch",
            "choice": title,
            "rationale": "The sketch is the specification so far.",
        }],
        "risks": clean_list(raw.get("risks"), ["Not assessed yet."]),
        "tasks": [task for task in tasks if task] or [title],
        "requirements": requirements,
        "pipeline": pipeline if len(pipeline) >= 2 else [],
    }


# --------------------------------------------------------------------------
# Rendering


def bullets(items):
    return "".join(f"- {item}\n" for item in items)


def render_proposal(plan, source):
    impact = plan["impact"]
    lines = [
        f"# Proposal: {plan['title']}",
        "",
        "## Why",
        "",
        plan["why"],
        "",
        "## What Changes",
        "",
        bullets(plan["what_changes"]).rstrip("\n"),
        "",
        "## Impact",
        "",
    ]
    if impact["files"]:
        files = ", ".join(f"`{path}`" for path in impact["files"])
        lines.append(f"- **Files**: {files}")
    lines.append(f"- **Risk**: {impact['risk']}")
    if impact["non_goals"]:
        lines.append(f"- **Non-goals**: {'; '.join(impact['non_goals'])}.")
    lines += [
        f"- **Source**: sketch `{source['id']}` ({source['compiled_by']}).",
        "",
        "## Affected Specs",
        "",
        f"- `{plan['capability']}`: {plan['summary'][0]}",
    ]
    return "\n".join(lines) + "\n"


def render_design(plan, source):
    lines = [
        f"# Design: {plan['title']}",
        "",
        "## Context",
        "",
        plan["context"],
        "",
        "## Decisions",
        "",
    ]
    for number, decision in enumerate(plan["decisions"], start=1):
        lines += [
            f"### {number}. {decision['title']}",
            "",
            f"**Choice:** {decision['choice']}",
            "",
            f"**Rationale:** {decision['rationale']}",
            "",
        ]
    if plan["pipeline"]:
        lines += ["### Pipeline", "", "Stages, in order:", ""]
        for n, stage in enumerate(plan["pipeline"], start=1):
            desc = stage.get("description") or ""
            suffix = f" — {desc}" if desc else ""
            lines.append(f"{n}. {stage['label']}{suffix}")
        lines += [
            "",
            "`workflow.ncl` is an inert starter Lattice DAG; each stage fails "
            "closed until a reviewer replaces its stub with an approved command.",
            "",
        ]
    lines += ["## Risks", "", bullets(plan["risks"]).rstrip("\n"), "",
              "## Sketch", ""]
    lines.append(f"- Image: `{source['image']}` (sha256 `{source['sha256']}`)")
    if source["intent"]:
        lines.append(f"- Intent: {source['intent']}")
    if source.get("mneme_target"):
        lines.append(f"- Mneme: `{source['mneme_target']}`")
    return "\n".join(lines) + "\n"


def render_tasks(plan):
    """Serial checkbox tasks with Cairn concurrency markers and the
    requirement IDs they implement."""
    refs = " ".join(f"r[{req['id']}]" for req in plan["requirements"])
    lines = []
    for number, task in enumerate(plan["tasks"], start=1):
        after = f" [after:t{number - 1}]" if number > 1 else ""
        lines.append(f"- [ ] [serial] [task:t{number}]{after} {task} {refs}\n")
    return f"# Tasks: {plan['title']}\n\n" + "".join(lines)


def render_spec(plan):
    lines = ["## ADDED Requirements", ""]
    for requirement in plan["requirements"]:
        lines += [
            f"### Requirement: {requirement['name']}",
            "",
            f"r[{requirement['id']}] {requirement['statement']}",
            "",
        ]
        for scenario in requirement["scenarios"]:
            lines += [
                f"#### Scenario: {scenario['name']}",
                "",
                f"- GIVEN {scenario['given']}",
                f"- WHEN {scenario['when']}",
                f"- THEN {scenario['then']}",
                "",
            ]
    return "\n".join(lines).rstrip("\n") + "\n"


def sanitize_lattice_text(text):
    """Remove control characters and Lattice expression delimiters ({{ / }})."""
    cleaned = "".join(" " if ord(ch) < 32 or ord(ch) == 127 else ch for ch in text)
    return cleaned.replace("{{", "(").replace("}}", ")")


def nickel_string(text):
    """A Nickel string literal. Nickel knows \\n \\r \\t \\" \\\\ and \\%,
    not JSON's \\uXXXX, so other control characters become spaces."""
    escapes = {"\\": "\\\\", '"': '\\"', "\n": "\\n", "\r": "\\r", "\t": "\\t"}
    body = "".join(
        escapes.get(ch, " " if ord(ch) < 32 or ord(ch) == 127 else ch)
        for ch in text
    )
    return '"' + body.replace("%{", "\\%{") + '"'


def render_workflow(plan, created):
    """An inert, fail-closed starter Lattice DAG with one node per sketched
    stage. Never embeds raw LLM-supplied shell commands."""
    nodes, edges, configs = [], [], []
    for index, stage in enumerate(plan["pipeline"]):
        node_id = index + 1
        base = node_id * 10
        label = sanitize_lattice_text(stage["label"])
        desc = sanitize_lattice_text(stage.get("description") or label)
        nodes.append(
            f"    {{ id = {node_id}, label = {nickel_string(label)}, "
            f"x = {index * 28}, y = 0, "
            f"input_ports = [{{ id = {base}, label = \"stdin\", "
            f"type_tag = \"string\" }}], "
            f"output_ports = [{{ id = {base + 1}, label = \"stdout\", "
            f"type_tag = \"string\" }}, {{ id = {base + 2}, label = \"stderr\", "
            f"type_tag = \"string\" }}, {{ id = {base + 3}, label = \"exit\", "
            f"type_tag = \"exitcode\" }}] }},"
        )
        if index:
            edges.append(
                f"    {{ source = {(node_id - 1) * 10 + 1}, target = {base} }},"
            )
        message = (
            f"draft stage {label!r} is unimplemented ({desc}); "
            "replace with an approved command before running"
        )
        command = f"printf '%s\\n' {shlex.quote(message)} >&2; exit 1"
        configs.append(
            f"    shell_config {node_id} {nickel_string(command)} "
            f"{'true' if index else 'false'},"
        )
    return f"""\
# Inert starter Lattice DAG for "{sanitize_lattice_text(plan['title'])}" (compiled from a sketch).
# Draft stages fail closed until reviewed and replaced with approved commands.
# Validate: lattice import --check {plan['change_name']}.ncl
let Port = {{ id | Number, label | String, type_tag | String }} in
let Node = {{ id | Number, label | String, x | Number, y | Number, input_ports | Array Port, output_ports | Array Port }} in
let Edge = {{ source | Number, target | Number }} in
let EnvVar = {{ key | String, value | String }} in
let SecretEnvVar = {{ name | String, provider | String, key | String, field | Array String }} in
let NodeConfig = {{ node_id | Number, kind | String, command | String, cwd | Array String, env | Array EnvVar, secret_env | Array SecretEnvVar, http_method | String, url | String, headers | Array EnvVar, body | Array String, file_operation | String, file_path | String, file_content | Array String, overwrite | Bool, allowed_roots | Array String, timeout_secs | Number, pipe_stdin | Bool }} in
let Meta = {{ name | String, description | String, created | String, modified | String }} in
let Workflow = {{ meta | Meta, nodes | Array Node, edges | Array Edge, configs | Array NodeConfig }} in
let shell_config = fun config_node_id config_command config_pipe => {{
  node_id = config_node_id,
  kind = "shell",
  command = config_command,
  cwd = [],
  env = [],
  secret_env = [],
  http_method = "",
  url = "",
  headers = [],
  body = [],
  file_operation = "",
  file_path = "",
  file_content = [],
  overwrite = false,
  allowed_roots = [],
  timeout_secs = 300,
  pipe_stdin = config_pipe,
}} in
(
{{
  meta = {{
    name = {nickel_string(plan['change_name'])},
    description = {nickel_string(sanitize_lattice_text(plan['title']))},
    created = {nickel_string(created)},
    modified = {nickel_string(created)},
  }},
  nodes = [
{chr(10).join(nodes)}
  ],
  edges = [
{chr(10).join(edges)}
  ],
  configs = [
{chr(10).join(configs)}
  ],
}}
) | Workflow
"""


def new_file_diff(files):
    """Unified git diff creating ``files`` ({repo path: text})."""
    chunks = []
    for path, text in sorted(files.items()):
        lines = text.splitlines()
        chunks.append(
            f"diff --git a/{path} b/{path}\n"
            "new file mode 100644\n"
            "--- /dev/null\n"
            f"+++ b/{path}\n"
            f"@@ -0,0 +1,{len(lines)} @@\n"
            + "".join(f"+{line}\n" for line in lines)
        )
    return "".join(chunks)


# --------------------------------------------------------------------------
# Bundle digesting & verification


def collect_staged_bundle(session, change_name):
    """Read staged diff, Cairn files, and optional workflow from ``session``
    while rejecting symlinks and path escapes."""
    validate_slug(change_name, "change_name")
    diff_path = ensure_contained_path(session, ("change.diff",), must_exist=True)
    diff_bytes = diff_path.read_bytes()

    change_dir = ensure_contained_path(
        session, ("cairn-change",), must_exist=True, expect_dir=True
    )
    change_real = os.path.realpath(change_dir)
    cairn_files = {}
    for root, dirs, files in os.walk(change_dir, followlinks=False):
        dirs.sort()
        files.sort()
        root_path = Path(root)
        reject_symlink(root_path)
        for name in dirs:
            reject_symlink(root_path / name)
        for name in files:
            entry = root_path / name
            reject_symlink(entry)
            st = entry.lstat()
            if not stat.S_ISREG(st.st_mode):
                raise SketchError(f"non-regular file in staged change: {entry}")
            entry_real = os.path.realpath(entry)
            if os.path.commonpath([change_real, entry_real]) != change_real:
                raise SketchError(f"staged file {entry} escaped {change_dir}")
            rel = entry.relative_to(change_dir).as_posix()
            cairn_files[rel] = entry.read_bytes()
    if not cairn_files:
        raise SketchError(f"staged change directory {change_dir} is empty")

    workflow_path = session / "workflow.ncl"
    reject_symlink(workflow_path)
    workflow_bytes = None
    if workflow_path.exists():
        st = workflow_path.lstat()
        if not stat.S_ISREG(st.st_mode):
            raise SketchError(f"expected regular file: {workflow_path}")
        workflow_bytes = workflow_path.read_bytes()

    return diff_bytes, cairn_files, workflow_bytes


def compute_artifact_sha256(session, project, base_rev, change_name):
    """Deterministic SHA-256 over project, base_rev, change_name, change.diff,
    all staged Cairn files, and optional workflow.ncl."""
    validate_project_slug(project)
    if base_rev and not GIT_REV_RE.fullmatch(base_rev):
        raise SketchError(f"invalid base_rev {base_rev!r}")
    diff_bytes, cairn_files, workflow_bytes = collect_staged_bundle(
        session, change_name
    )
    envelope = {
        "schema_version": SCHEMA_VERSION,
        "project": project,
        "base_rev": base_rev or "",
        "change_name": change_name,
        "diff_sha256": hashlib.sha256(diff_bytes).hexdigest(),
        "cairn_files": [
            {"path": rel, "sha256": hashlib.sha256(data).hexdigest()}
            for rel, data in sorted(cairn_files.items())
        ],
        "workflow_sha256": (
            hashlib.sha256(workflow_bytes).hexdigest()
            if workflow_bytes is not None
            else None
        ),
    }
    canonical = json.dumps(envelope, sort_keys=True, separators=(",", ":")).encode(
        "utf-8"
    )
    return hashlib.sha256(canonical).hexdigest()


def verify_diff_matches_staged(session, change_name):
    """Ensure ``change.diff`` matches the exact staged Cairn files and DAG."""
    diff_bytes, cairn_files, workflow_bytes = collect_staged_bundle(
        session, change_name
    )
    try:
        repo_files = {
            f".cairn/changes/{change_name}/{rel}": data.decode("utf-8")
            for rel, data in cairn_files.items()
        }
        if workflow_bytes is not None:
            repo_files[f"workflows/{change_name}.ncl"] = workflow_bytes.decode(
                "utf-8"
            )
    except UnicodeDecodeError as error:
        raise SketchError(f"staged file is not valid UTF-8: {error}") from error
    expected = new_file_diff(repo_files).encode("utf-8")
    if not hmac.compare_digest(diff_bytes, expected):
        raise SketchError(
            "staged change.diff does not match staged Cairn files; refusing"
        )


# --------------------------------------------------------------------------
# Subcommands


def load_capture(args):
    """Merge the capture manifest (if any) with explicit flags, strictly
    confining session staging to ``$XDG_STATE_HOME/onix-sketch/sessions/<id>``."""
    capture = read_json_arg(args.capture) if args.capture else {}
    raw_id = capture.get("id")
    sketch_id = validate_session_id(raw_id) if raw_id is not None else new_sketch_id()
    session = derive_session_dir(sketch_id, create=True)

    if "dir" in capture and capture["dir"] is not None:
        verify_exact_path(capture["dir"], session, "capture manifest dir")

    image_arg = args.image or capture.get("image")
    target = ensure_contained_path(session, ("sketch.png",), must_exist=False)
    image = Path(image_arg) if image_arg else target
    reject_symlink(image, f"image {image}")
    reject_symlink(target, f"target image {target}")

    image_bytes, image_meta = png_metadata(image)
    if os.path.realpath(image) != os.path.realpath(target):
        write_atomic(target, image_bytes, base_dir=session, mode=0o600)

    intent = (
        args.intent if args.intent is not None else capture.get("intent") or ""
    ).strip()
    project = (
        args.project
        or os.environ.get("ONIX_SKETCH_PROJECT")
        or capture.get("project")
        or DEFAULT_PROJECT
    )
    mneme = capture.get("mneme") if isinstance(capture.get("mneme"), dict) else {}
    captured_at = parse_rfc3339(capture.get("created_at"))
    return (
        sketch_id,
        session,
        target,
        image_bytes,
        image_meta,
        intent,
        project,
        mneme.get("target"),
        captured_at,
    )


def cmd_compile(args):
    (
        sketch_id,
        session,
        image,
        image_bytes,
        image_meta,
        intent,
        project,
        mneme_target,
        captured_at,
    ) = load_capture(args)
    project = resolve_project(project)
    checkout = try_find_checkout(project)
    base_rev = git_head_rev(checkout) if checkout else ""
    dry_run = args.dry_run or env_flag("ONIX_SKETCH_DRY_RUN")
    created_at = captured_at or now_rfc3339()

    if dry_run:
        compiled_by = "offline template"
        raw_plan = template_plan(intent, sketch_id, image_meta)
    else:
        model, raw_plan = vision_request(image_bytes, intent, project, args)
        compiled_by = f"vision model {model}"
    plan = normalize_plan(raw_plan, sketch_id)
    write_atomic(
        ensure_contained_path(session, ("plan.json",)),
        json.dumps(plan, indent=2) + "\n",
        base_dir=session,
        mode=0o600,
    )

    source = {
        "id": sketch_id,
        "image": str(image),
        "sha256": image_meta["sha256"],
        "intent": intent,
        "compiled_by": compiled_by,
        "mneme_target": mneme_target,
    }
    safe_clear_change_dir(session)
    change_dir = ensure_owned_dir(session, "cairn-change", create=True, mode=0o700)
    capability = validate_slug(plan["capability"], "capability")
    contents = {
        ("metadata.json",): json.dumps(METADATA) + "\n",
        ("proposal.md",): render_proposal(plan, source),
        ("design.md",): render_design(plan, source),
        ("tasks.md",): render_tasks(plan),
        ("specs", capability, "spec.md"): render_spec(plan),
    }
    for rel_parts, text in contents.items():
        dest = ensure_contained_path(change_dir, rel_parts)
        write_atomic(dest, text, base_dir=change_dir, mode=0o600)

    repo_files = {
        f".cairn/changes/{plan['change_name']}/{'/'.join(rel_parts)}": text
        for rel_parts, text in contents.items()
    }
    workflow_path = ensure_contained_path(session, ("workflow.ncl",))
    if plan["pipeline"]:
        workflow = render_workflow(plan, created_at)
        write_atomic(workflow_path, workflow, base_dir=session, mode=0o600)
        repo_files[f"workflows/{plan['change_name']}.ncl"] = workflow
    else:
        reject_symlink(workflow_path)
        workflow_path.unlink(missing_ok=True)
    diff_path = ensure_contained_path(session, ("change.diff",))
    write_atomic(diff_path, new_file_diff(repo_files), base_dir=session, mode=0o600)

    artifact_sha256 = compute_artifact_sha256(
        session, project, base_rev, plan["change_name"]
    )
    result = {
        "schema_version": SCHEMA_VERSION,
        "id": sketch_id,
        "dir": str(session),
        "project": project,
        "base_rev": base_rev,
        "title": plan["title"],
        "summary": plan["summary"],
        "change_name": plan["change_name"],
        "change_dir": str(change_dir),
        "workflow_path": str(workflow_path) if plan["pipeline"] else None,
        "diff_path": str(diff_path),
        "worktree_path": planned_worktree(project, sketch_id),
        "artifact_sha256": artifact_sha256,
        "compiled_by": compiled_by,
        "image": str(image),
        "intent": intent,
        "created_at": created_at,
    }
    write_atomic(
        ensure_contained_path(session, ("compile.json",)),
        json.dumps(result, indent=2) + "\n",
        base_dir=session,
        mode=0o600,
    )
    return result


def self_command():
    explicit = os.environ.get("ONIX_SKETCH_COMPILE_BIN")
    if explicit:
        return explicit
    return "sketch-compile" if shutil.which("sketch-compile") else (
        os.path.realpath(sys.argv[0])
    )


def build_card(result, session, diff_path):
    sketch_id = validate_session_id(result["id"])
    card_id = validate_card_id(f"sketch-{sketch_id}")
    project = validate_project_slug(result["project"])
    artifact_sha256 = validate_sha256(result["artifact_sha256"], "artifact_sha256")
    summary = [clean_text(line) for line in result["summary"] if clean_text(line)]
    summary.append(
        f"Stages Cairn change `{result['change_name']}` for {project}"
    )
    if result.get("workflow_path"):
        summary.append("Includes an inert starter Lattice DAG")
    summary.append(
        f"Compiled by {result['compiled_by']} (sha256 {artifact_sha256[:16]})"
    )
    return {
        "schema_version": SCHEMA_VERSION,
        "id": card_id,
        "kind": "sketch-cairn",
        "title": result["title"],
        "summary": summary,
        "severity": "info",
        "project": project,
        "created_at": now_rfc3339(),
        "proof_status": "pending",
        "diff_path": str(diff_path),
        "worktree_path": planned_worktree(project, sketch_id),
        "actions": {
            "approve_cmd": [
                self_command(),
                "promote",
                "--session",
                sketch_id,
                "--expected-project",
                project,
                "--expected-sha256",
                artifact_sha256,
            ],
            "jump_target": str(session),
        },
    }


def cmd_card(result):
    required = (
        "id",
        "project",
        "title",
        "summary",
        "change_name",
        "diff_path",
        "worktree_path",
        "artifact_sha256",
        "compiled_by",
    )
    missing = [key for key in required if key not in result]
    if missing:
        raise SketchError(f"compile result lacks {', '.join(missing)}")
    if not isinstance(result["summary"], list):
        raise SketchError("compile result summary must be a list")

    sketch_id = validate_session_id(result["id"])
    project = validate_project_slug(result["project"])
    change_name = validate_slug(result["change_name"], "change_name")
    expected_sha256 = validate_sha256(result["artifact_sha256"], "artifact_sha256")
    base_rev = result.get("base_rev") or ""
    if base_rev and not GIT_REV_RE.fullmatch(base_rev):
        raise SketchError(f"invalid base_rev {base_rev!r}")

    session = derive_session_dir(sketch_id, create=False)
    if "dir" in result and result["dir"] is not None:
        verify_exact_path(result["dir"], session, "compile result dir")

    diff_path = ensure_contained_path(session, ("change.diff",), must_exist=True)
    verify_exact_path(result["diff_path"], diff_path, "compile result diff_path")

    actual_sha256 = compute_artifact_sha256(session, project, base_rev, change_name)
    if not hmac.compare_digest(actual_sha256, expected_sha256):
        raise SketchError(
            "staged artifact digest does not match compile result; recompile first"
        )
    verify_diff_matches_staged(session, change_name)

    card = build_card(result, session, diff_path)
    cards_dir = ensure_cards_dir(create=True)
    card_path = ensure_contained_path(cards_dir, (f"{card['id']}.json",))
    write_atomic(
        card_path,
        json.dumps(card, indent=2) + "\n",
        base_dir=cards_dir,
        mode=0o600,
    )
    return {"card_path": str(card_path), "card": card}


def run_checked(argv, cwd=None):
    try:
        proc = subprocess.run(argv, cwd=cwd, capture_output=True, text=True,
                              timeout=120)
    except (OSError, subprocess.SubprocessError) as error:
        raise SketchError(f"{argv[0]}: {error}") from error
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise SketchError(f"{' '.join(argv[:3])} failed: {detail}")
    return proc.stdout


def git_common_dir(repo_dir):
    raw = run_checked(["git", "-C", str(repo_dir), "rev-parse", "--git-common-dir"]).strip()
    path = Path(raw)
    if not path.is_absolute():
        path = Path(repo_dir) / path
    return os.path.realpath(path)


def verify_worktree_ownership(worktree, expected_wt, checkout):
    """Confirm the returned worktree matches the planned path under the owned
    worktree root and belongs to ``checkout``."""
    reject_symlink(worktree, f"worktree {worktree}")
    if not worktree.is_dir():
        raise SketchError(f"worktree {worktree} does not exist")
    wt_root = worktree_root()
    reject_symlink(wt_root, f"worktree root {wt_root}")
    wt_root_real = os.path.realpath(wt_root)
    wt_real = os.path.realpath(worktree)
    expected_real = os.path.realpath(expected_wt)
    if wt_real != expected_real:
        raise SketchError(
            f"returned worktree {worktree} does not match expected {expected_wt}"
        )
    if os.path.commonpath([wt_root_real, wt_real]) != wt_root_real or wt_real == wt_root_real:
        raise SketchError(f"worktree {worktree} escaped {wt_root}")
    toplevel = os.path.realpath(
        run_checked(["git", "-C", str(worktree), "rev-parse", "--show-toplevel"]).strip()
    )
    if toplevel != wt_real:
        raise SketchError(f"worktree toplevel {toplevel} does not match {worktree}")
    if git_common_dir(worktree) != git_common_dir(checkout):
        raise SketchError(f"worktree {worktree} does not belong to {checkout}")


def cleanup_failed_attempt(checkout, worktree, branch, attempt_path):
    """Best-effort rollback of ONLY this session's failed promotion attempt."""
    if worktree and worktree.exists() and not worktree.is_symlink():
        subprocess.run(
            ["git", "-C", str(checkout), "worktree", "remove", "--force", str(worktree)],
            capture_output=True,
            text=True,
            timeout=60,
        )
    if branch:
        subprocess.run(
            ["git", "-C", str(checkout), "branch", "-D", branch],
            capture_output=True,
            text=True,
            timeout=30,
        )
    if not worktree or not worktree.exists():
        attempt_path.unlink(missing_ok=True)


def cmd_promote(args):
    session_id = validate_session_id(args.session)
    expected_project = validate_project_slug(args.expected_project)
    expected_sha256 = validate_sha256(args.expected_sha256, "expected-sha256")

    session = derive_session_dir(session_id, create=False)
    previous = ensure_contained_path(session, ("promoted.json",))
    if previous.exists():
        done = read_json_arg(str(previous))
        raise SketchError(
            f"already promoted to {done.get('worktree_path')} "
            f"({done.get('commit', '')[:12]})"
        )

    compile_path = ensure_contained_path(session, ("compile.json",), must_exist=True)
    result = read_json_arg(str(compile_path))
    if result.get("id") != session_id:
        raise SketchError(
            f"session compile.json id {result.get('id')!r} does not match {session_id!r}"
        )
    if result.get("project") != expected_project:
        raise SketchError(
            f"project mismatch: expected {expected_project!r}, "
            f"staged {result.get('project')!r}"
        )
    if not isinstance(result.get("artifact_sha256"), str) or not hmac.compare_digest(
        result["artifact_sha256"], expected_sha256
    ):
        raise SketchError(
            "compile.json artifact_sha256 does not match --expected-sha256; refusing"
        )
    if "dir" in result and result["dir"] is not None:
        verify_exact_path(result["dir"], session, "compile.json dir")

    change_name = validate_slug(result.get("change_name"), "change_name")
    base_rev = result.get("base_rev") or ""
    if base_rev and not GIT_REV_RE.fullmatch(base_rev):
        raise SketchError(f"invalid base_rev {base_rev!r}")

    diff_path = ensure_contained_path(session, ("change.diff",), must_exist=True)
    if "diff_path" in result and result["diff_path"] is not None:
        verify_exact_path(result["diff_path"], diff_path, "compile.json diff_path")

    # Recompute digest from on-disk staged artifacts and fail closed on any drift.
    actual_sha256 = compute_artifact_sha256(
        session, expected_project, base_rev, change_name
    )
    if not hmac.compare_digest(actual_sha256, expected_sha256):
        raise SketchError(
            f"staged artifact digest mismatch: expected {expected_sha256}, "
            f"got {actual_sha256}; refusing to promote mutated artifacts"
        )
    verify_diff_matches_staged(session, change_name)

    slug = f"sketch-{session_id}"
    branch = f"sketch/{session_id}"
    checkout = find_checkout(expected_project)
    if base_rev:
        run_checked([
            "git", "-C", str(checkout), "cat-file", "-e", f"{base_rev}^{{commit}}",
        ])

    expected_wt = Path(planned_worktree(expected_project, session_id))
    attempt_path = ensure_contained_path(session, ("promote-attempt.json",))
    if expected_wt.exists() or expected_wt.is_symlink():
        reject_symlink(expected_wt, f"existing worktree {expected_wt}")
        if not attempt_path.exists():
            raise SketchError(
                f"worktree path {expected_wt} already exists outside a tracked attempt"
            )
        prev_attempt = read_json_arg(str(attempt_path))
        if (
            prev_attempt.get("branch") != branch
            or prev_attempt.get("worktree_path") != str(expected_wt)
        ):
            raise SketchError("existing promote-attempt.json does not match session")
        verify_worktree_ownership(expected_wt, expected_wt, checkout)
        cleanup_failed_attempt(checkout, expected_wt, branch, attempt_path)

    create_cmd = [
        "onix-worktree-gc", "new", expected_project, slug, "--json",
        "--roots", str(checkout),
    ]
    if base_rev:
        create_cmd.append(base_rev)
    created = json.loads(run_checked(create_cmd))
    worktree_raw = created.get("worktree_path")
    if not isinstance(worktree_raw, str) or not worktree_raw:
        raise SketchError("onix-worktree-gc returned no worktree_path")
    worktree = Path(worktree_raw)
    verify_worktree_ownership(worktree, expected_wt, checkout)

    write_atomic(
        attempt_path,
        json.dumps({
            "schema_version": SCHEMA_VERSION,
            "id": session_id,
            "project": expected_project,
            "worktree_path": str(worktree),
            "branch": branch,
            "artifact_sha256": expected_sha256,
            "started_at": now_rfc3339(),
        }, indent=2) + "\n",
        base_dir=session,
        mode=0o600,
    )

    branch_created = False
    try:
        run_checked(["git", "-C", str(worktree), "switch", "-c", branch])
        branch_created = True
        run_checked(["git", "-C", str(worktree), "apply", "--index", "--", str(diff_path)])
        title = clean_text(result.get("title"), f"Sketch {session_id}")
        compiled_by = clean_text(result.get("compiled_by"), "unknown")
        message = (
            f"cairn({change_name}): stage sketch change\n\n"
            f"{title}\n\n"
            f"Compiled from sketch {session_id} by {compiled_by}.\n"
            f"Artifact-SHA256: {expected_sha256}\n"
        )
        run_checked(["git", "-C", str(worktree), "commit", "--quiet", "-m", message])
        commit = run_checked(["git", "-C", str(worktree), "rev-parse", "HEAD"]).strip()
        promoted = {
            "schema_version": SCHEMA_VERSION,
            "id": session_id,
            "project": expected_project,
            "base_rev": base_rev,
            "artifact_sha256": expected_sha256,
            "worktree_path": str(worktree),
            "branch": branch,
            "commit": commit,
            "promoted_at": now_rfc3339(),
        }
        write_atomic(
            previous,
            json.dumps(promoted, indent=2) + "\n",
            base_dir=session,
            mode=0o600,
        )
        attempt_path.unlink(missing_ok=True)
        return promoted
    except BaseException:
        cleanup_failed_attempt(
            checkout, worktree, branch if branch_created else None, attempt_path
        )
        raise


def add_compile_flags(parser):
    parser.add_argument("--capture", help="capture manifest JSON (- = stdin)")
    parser.add_argument("--image", help="PNG to compile instead of the "
                        "manifest's sketch.png")
    parser.add_argument("--intent", help="spoken/typed intent text")
    parser.add_argument("--project", help="target repository (org/repo or "
                        f"a repo under ~/git; default {DEFAULT_PROJECT})")
    parser.add_argument("--dry-run", action="store_true",
                        help="offline deterministic template; no network")
    parser.add_argument("--url", help=f"chat completions URL ({DEFAULT_URL})")
    parser.add_argument("--allow-remote", action="store_true",
                        help="allow sending sketches to non-loopback vision origins")
    parser.add_argument("--model", help=f"model name ({DEFAULT_MODEL})")
    parser.add_argument("--timeout", type=int, help="request timeout seconds")


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="sketch-compile",
        description="Compile a pen sketch into a staged Cairn change.",
    )
    sub = parser.add_subparsers(dest="command", required=True)
    add_compile_flags(sub.add_parser("compile", help="sketch -> Cairn change"))
    card = sub.add_parser("card", help="compile result -> Decision Card")
    card.add_argument("--result", default="-",
                      help="compile result JSON (default - = stdin)")
    run = sub.add_parser("run", help="compile, then write the Decision Card")
    add_compile_flags(run)
    promote = sub.add_parser("promote", help="apply a verified staged change "
                             "to a fresh worktree of the target repository")
    promote.add_argument("--session", required=True,
                         help="validated sketch session ID under the owned staging root")
    promote.add_argument("--expected-project", required=True,
                         help="expected org/repo target pinned at review time")
    promote.add_argument("--expected-sha256", required=True,
                         help="expected 64-char SHA-256 bundle digest pinned at review time")
    args = parser.parse_args(argv)

    try:
        if args.command == "compile":
            emit(cmd_compile(args))
        elif args.command == "card":
            emit(cmd_card(read_json_arg(args.result)))
        elif args.command == "run":
            emit(cmd_card(cmd_compile(args)))
        else:
            emit(cmd_promote(args))
    except SketchError as error:
        print(f"sketch-compile: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
