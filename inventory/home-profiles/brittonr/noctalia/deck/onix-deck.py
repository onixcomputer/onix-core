"""onix-deck: an ephemeral, keyboard-first decision deck.

Gathers decision cards from four sources concurrently, each under a hard
timeout, and lets you clear them one keystroke at a time. The TUI exits as
soon as the deck reaches inbox zero, so the window it runs in vanishes.

Sources:
  local   staged card files in $XDG_STATE_HOME/onix-deck/cards/*.json
  kiln    open Kiln decisions (kiln-fleet decisions)
  swarm   FAIL / PASS / gate announcements (swarm-news read bots.announce)
  doctor  warnings and failures from onix-doctor --json

Usage:
  onix-deck                       interactive deck (needs a terminal)
  onix-deck --spawn               open the deck in a new terminal window,
                                  or notify "inbox zero" when it is empty
  onix-deck --list [--json] [--since RFC3339]   print the pending cards
  onix-deck --count [--json] [--since RFC3339]  print how many are pending
  onix-deck --approve ID [--yes] [--note TEXT]
  onix-deck --reject ID --note TEXT
  onix-deck --override ID --note TEXT
  onix-deck --snooze ID [--minutes N]

  --dry-run    report what approve/reject/override/snooze would do and
               change nothing (no commands, answers, journal or archive)
  --refresh    ignore the per-source cache and query every source now
  --sources    comma-separated subset of local,kiln,swarm,doctor

Keys: j/k or arrows move, a approve, r reject with a note (Tab records a
voice note with Earwig), v voice reject, o override, d inspect the diff,
Enter jump, s snooze 60m, g refresh, q quit.

Jump targets: kiln (Kiln cockpit), rex[:HOST[/SESSION]], herdr:SESSION,
herdr:SSH-TARGET/SESSION, window:NIRI-ID, repo:PATH, a directory, or an
http(s) URL. Without one, Enter opens a terminal in worktree_path.

Cards are schema_version 1 objects with id, kind (speculative-fix,
kiln-decision, swarm-gate, sketch-cairn, health-alert, taste-rule), title,
summary (a non-empty list of strings), severity, project, created_at and
proof_status, plus optional diff_path, diff_sha256, worktree_path and
actions {approve_cmd, jump_target}. Local card ids use [A-Za-z0-9._-] (at
most 128, starting alphanumeric), so they never collide with the
origin-prefixed ids of Kiln, swarm and doctor cards. kiln-decision cards come
only from the live Kiln source and never carry approve_cmd; a local file that
claims the kind is rejected. Before an approve_cmd runs, the deck shows its
full argv, working directory and the diff's sha256 and needs explicit
confirmation (y in the TUI, --yes on the command line); a diff_path that is
not a regular file, or no longer matches a pinned diff_sha256, blocks it.

Environment:
  ONIX_DECK_TERMINAL        terminal for --spawn and jumps (kitty)
  ONIX_DECK_SOURCE_TIMEOUT  seconds allowed for each remote source (2)
  ONIX_DECK_SNOOZE_MINUTES  snooze length (60)
  ONIX_DECK_SWARM_GROUP     newsgroup scanned for gate events (bots.announce)
  ONIX_DECK_SWARM_LAST      articles scanned (15)
  KILN_FLEET_SERVER         Kiln base URL when kiln-cockpit-gui is absent
"""

import argparse
import concurrent.futures
import curses
import datetime
import email.utils
import fcntl
import hashlib
import json
import os
import re
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time

SCHEMA_VERSION = 1
KINDS = ("speculative-fix", "kiln-decision", "swarm-gate", "sketch-cairn", "health-alert", "taste-rule")
SEVERITIES = ("critical", "warn", "info")
PROOF_STATUSES = ("verified", "pending", "failed", "none")
SOURCES = ("local", "kiln", "swarm", "doctor")
# Remote sources emit exactly one kind each; Kiln decisions come only from Kiln.
SOURCE_KINDS = {"kiln": "kiln-decision", "swarm": "swarm-gate", "doctor": "health-alert"}
# Local ids carry no ':', so a card file can never shadow (or, by being
# archived, hide) a Kiln, swarm or doctor card, whose ids are "<kind>:<ref>".
LOCAL_ID_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,127}\Z")
ORIGIN_ID_RE = re.compile(r"(?=.{3,128}\Z)[a-z][a-z-]*:[A-Za-z0-9._:@<>+=/-]+\Z")
SHA256_RE = re.compile(r"[0-9a-f]{64}\Z")
# onix-taste rejects journal lines whose fields exceed these UTF-8 byte counts.
TASTE_LIMITS = {"card_id": 128, "project": 128, "kind": 64, "note": 2000, "diff_summary": 4000}
# Remote sources are cached so frequent callers (the bar widget polls every
# 20 seconds) do not hit Kiln, the swarm server or the fleet on every call.
CACHE_TTL_SECONDS = {"kiln": 15, "swarm": 60, "doctor": 300}
SEVERITY_RANK = {"critical": 0, "warn": 1, "info": 2}


def env_float(name, default):
    try:
        return float(os.environ.get(name, default))
    except ValueError:
        return float(default)


def env_int(name, default):
    try:
        return int(os.environ.get(name, default))
    except ValueError:
        return int(default)


SOURCE_TIMEOUT = env_float("ONIX_DECK_SOURCE_TIMEOUT", 2)
SNOOZE_MINUTES = env_int("ONIX_DECK_SNOOZE_MINUTES", 60)
SWARM_GROUP = os.environ.get("ONIX_DECK_SWARM_GROUP", "bots.announce")
SWARM_LAST = env_int("ONIX_DECK_SWARM_LAST", 15)
TERMINAL = os.environ.get("ONIX_DECK_TERMINAL", "kitty")


def is_rio_terminal(terminal=None):
    return os.path.basename(terminal or TERMINAL) == "rio"


def terminal_dir_argv(path, terminal=None):
    term = terminal or TERMINAL
    flag = "--working-dir" if is_rio_terminal(term) else "--directory"
    return [term, flag, path]


def terminal_exec_argv(*cmd, app_id=None, title=None, terminal=None):
    term = terminal or TERMINAL
    argv = [term]
    if is_rio_terminal(term):
        if app_id:
            argv.extend(["--app-id", app_id])
        if title:
            argv.extend(["--title-placeholder", title])
        argv.append("-e")
    else:
        if app_id:
            argv.extend(["--class", app_id])
        if title:
            argv.extend(["--title", title])
    argv.extend(cmd)
    return argv


# --- Paths -------------------------------------------------------------------

def state_home():
    return os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")


def cache_home():
    return os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")


def deck_dir(*parts):
    return os.path.join(state_home(), "onix-deck", *parts)


def cards_dir():
    return deck_dir("cards")


def archive_dir():
    return deck_dir("archive")


def snooze_path():
    return deck_dir("snoozed.json")


def taste_path():
    return os.path.join(state_home(), "onix-mneme", "taste-events.jsonl")


def cache_path(source):
    return os.path.join(cache_home(), "onix-deck", source + ".json")


# --- Time --------------------------------------------------------------------

def now_utc():
    return datetime.datetime.now(datetime.timezone.utc)


def rfc3339(moment):
    return moment.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_time(text):
    if not isinstance(text, str) or not text:
        return None
    try:
        moment = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return None
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=datetime.timezone.utc)
    return moment


def age_label(text):
    moment = parse_time(text)
    if moment is None:
        return "?"
    seconds = max(0, int((now_utc() - moment).total_seconds()))
    if seconds < 90:
        return f"{seconds}s"
    if seconds < 5400:
        return f"{seconds // 60}m"
    if seconds < 172800:
        return f"{seconds // 3600}h"
    return f"{seconds // 86400}d"


# --- Files -------------------------------------------------------------------

def write_json_atomic(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    handle, temp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as out:
            json.dump(value, out, indent=2, sort_keys=True)
            out.write("\n")
        os.replace(temp, path)
    except BaseException:
        if os.path.exists(temp):
            os.unlink(temp)
        raise


def read_json(path, default):
    try:
        with open(path, encoding="utf-8") as source:
            return json.load(source)
    except (OSError, ValueError):
        return default


def archive_file(card_id):
    safe = re.sub(r"[^A-Za-z0-9._-]+", "_", card_id)[:80]
    digest = hashlib.sha256(card_id.encode()).hexdigest()[:12]
    return os.path.join(archive_dir(), f"{safe}-{digest}.json")


def is_archived(card_id):
    return os.path.exists(archive_file(card_id))


# --- Card model --------------------------------------------------------------

class CardError(ValueError):
    pass


def required_string(raw, field):
    value = raw.get(field)
    if not isinstance(value, str) or not value.strip():
        raise CardError(f"card has no {field}")
    return value


def optional_string(raw, field):
    value = raw.get(field)
    if value is None:
        return ""
    if not isinstance(value, str):
        raise CardError(f"{field} must be a string")
    return value


def origin_id(kind, ref):
    """Namespace a remote reference as "<kind>:<ref>", hashing unusual refs."""
    candidate = f"{kind}:{ref}"
    if ORIGIN_ID_RE.match(candidate):
        return candidate
    return f"{kind}:sha256-{hashlib.sha256(str(ref).encode()).hexdigest()[:32]}"


def normalize_card(raw, source, source_ref=None, path=None):
    """Validate a card against the shared v1 schema.

    `source` and `source_ref` come from the loader, never from the card, so a
    local file cannot pose as a Kiln decision or point at one.
    """
    if source not in SOURCES:
        raise CardError(f"unknown source {source!r}")
    if not isinstance(raw, dict):
        raise CardError("card is not a JSON object")
    version = raw.get("schema_version")
    if type(version) is not int or version != SCHEMA_VERSION:
        raise CardError(f"unsupported schema_version {version!r}")
    card_id = raw.get("id")
    id_pattern = LOCAL_ID_RE if source == "local" else ORIGIN_ID_RE
    if not isinstance(card_id, str) or not id_pattern.match(card_id):
        raise CardError(f"invalid card id {card_id!r}")
    kind = raw.get("kind")
    if not isinstance(kind, str) or kind not in KINDS:
        raise CardError(f"unknown kind {kind!r}")
    if source == "local" and kind == "kiln-decision":
        raise CardError("kind kiln-decision is reserved for live Kiln decisions")
    if source in SOURCE_KINDS and kind != SOURCE_KINDS[source]:
        raise CardError(f"{source} cards must have kind {SOURCE_KINDS[source]}")
    title = required_string(raw, "title")
    summary = raw.get("summary")
    if not isinstance(summary, list) or not summary or not all(isinstance(line, str) for line in summary):
        raise CardError("summary must be a non-empty list of strings")
    severity = raw.get("severity")
    if not isinstance(severity, str) or severity not in SEVERITIES:
        raise CardError(f"severity {severity!r} is not one of {', '.join(SEVERITIES)}")
    project = required_string(raw, "project")
    created_at = raw.get("created_at")
    if parse_time(created_at) is None:
        raise CardError(f"created_at {created_at!r} is not RFC 3339")
    proof = raw.get("proof_status")
    if not isinstance(proof, str) or proof not in PROOF_STATUSES:
        raise CardError(f"proof_status {proof!r} is not one of {', '.join(PROOF_STATUSES)}")
    diff_path = optional_string(raw, "diff_path")
    diff_sha256 = optional_string(raw, "diff_sha256")
    if diff_sha256 and not SHA256_RE.match(diff_sha256):
        raise CardError("diff_sha256 must be 64 lower-case hex digits")
    if diff_sha256 and not diff_path:
        raise CardError("diff_sha256 needs a diff_path")
    worktree_path = optional_string(raw, "worktree_path")
    actions = raw.get("actions")
    if actions is None:
        actions = {}
    if not isinstance(actions, dict):
        raise CardError("actions must be an object")
    approve_cmd = actions.get("approve_cmd")
    if approve_cmd is None:
        approve_cmd = []
    if not isinstance(approve_cmd, list) or not all(isinstance(arg, str) for arg in approve_cmd):
        raise CardError("actions.approve_cmd must be an argv list of strings")
    if approve_cmd and not approve_cmd[0]:
        raise CardError("actions.approve_cmd has an empty program name")
    jump_target = optional_string(actions, "jump_target")
    if kind == "kiln-decision":
        if approve_cmd:
            raise CardError("kiln-decision cards cannot carry approve_cmd")
        if not isinstance(source_ref, str) or not source_ref.strip():
            raise CardError("kiln-decision card has no decision reference")
    card = {
        "schema_version": SCHEMA_VERSION,
        "id": card_id,
        "kind": kind,
        "title": title,
        "summary": summary,
        "severity": severity,
        "project": project,
        "created_at": created_at,
        "proof_status": proof,
        "diff_path": diff_path,
        "diff_sha256": diff_sha256,
        "worktree_path": worktree_path,
        "actions": {"approve_cmd": approve_cmd, "jump_target": jump_target},
        "source": source,
    }
    if source_ref is not None:
        card["source_ref"] = source_ref
    if path is not None:
        card["_path"] = path
    return card


def is_kiln_decision(card):
    """True only for a decision the live Kiln source loaded, with its reference."""
    ref = card.get("source_ref")
    return all((
        card.get("source") == "kiln",
        card.get("kind") == "kiln-decision",
        isinstance(ref, str) and bool(ref.strip()),
        not card["actions"]["approve_cmd"],
    ))


def public_card(card):
    return {key: value for key, value in card.items() if not key.startswith("_")}


def sort_cards(cards):
    def key(card):
        moment = parse_time(card["created_at"])
        stamp = moment.timestamp() if moment else 0
        return (SEVERITY_RANK[card["severity"]], -stamp, card["id"])
    return sorted(cards, key=key)


# --- Sources -----------------------------------------------------------------

def run_bounded(argv, timeout=None):
    """Run argv with a hard timeout; returns CompletedProcess or raises.

    The command gets its own process group so a timeout also kills any
    children it started (a wrapper script's real client, for example).
    """
    limit = SOURCE_TIMEOUT if timeout is None else timeout
    process = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, text=True, start_new_session=True)
    try:
        stdout, stderr = process.communicate(timeout=limit)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.communicate()
        raise
    return subprocess.CompletedProcess(argv, process.returncode, stdout, stderr)


def source_local():
    cards, problems = [], []
    directory = cards_dir()
    try:
        names = sorted(name for name in os.listdir(directory) if name.endswith(".json"))
    except FileNotFoundError:
        return cards, {"ok": True, "count": 0}
    for name in names:
        path = os.path.join(directory, name)
        try:
            with open(path, encoding="utf-8") as source:
                raw = json.load(source)
            cards.append(normalize_card(raw, "local", path=path))
        except (OSError, ValueError) as error:
            problems.append(f"{name}: {error}")
    status = {"ok": not problems, "count": len(cards)}
    if problems:
        status["error"] = "; ".join(problems)
    return cards, status


def decision_list(payload):
    decisions = payload.get("decisions", []) if isinstance(payload, dict) else []
    if isinstance(decisions, dict):
        return [dict(value, identity=value.get("identity", key))
                for key, value in decisions.items() if isinstance(value, dict)]
    return decisions if isinstance(decisions, list) else []


def identity_text(value):
    if isinstance(value, str):
        return value
    return json.dumps(value, sort_keys=True, separators=(",", ":"))


def source_kiln():
    if shutil.which("kiln-fleet") is None:
        return [], {"ok": True, "count": 0, "absent": "kiln-fleet not installed"}
    result = run_bounded(["kiln-fleet", "decisions"])
    if result.returncode != 0:
        raise RuntimeError(f"kiln-fleet decisions exited {result.returncode}: {result.stderr.strip()[:200]}")
    cards = []
    for decision in decision_list(json.loads(result.stdout)):
        if not isinstance(decision, dict):
            continue
        if decision.get("answer") is not None or decision.get("closed_ms") is not None:
            continue
        identity = decision.get("identity", decision.get("id"))
        if identity is None:
            continue
        identity = identity_text(identity)
        question = str(decision.get("question") or decision.get("text") or "open decision")
        raised_ms = decision.get("raised_ms")
        created = (
            datetime.datetime.fromtimestamp(raised_ms / 1000, datetime.timezone.utc)
            if isinstance(raised_ms, (int, float)) else now_utc()
        )
        summary = [question]
        if decision.get("attempt") is not None:
            summary.append(f"attempt {identity_text(decision['attempt'])}")
        raw = {
            "schema_version": SCHEMA_VERSION,
            "id": origin_id("kiln-decision", identity),
            "kind": "kiln-decision",
            "title": " ".join(question.split())[:120],
            "summary": summary,
            "severity": "warn",
            "project": "kiln",
            "created_at": rfc3339(created),
            "proof_status": "none",
            "actions": {"approve_cmd": [], "jump_target": "kiln"},
        }
        cards.append(normalize_card(raw, "kiln", source_ref=identity))
    return cards, {"ok": True, "count": len(cards)}


# Verdicts are whole words. "pass" is ordinary English, so only the
# upper-case PASS verdict counts; failures match in any case.
SWARM_FAIL = re.compile(r"\bFAIL(?:ED|URE|S)?\b|\brejected\b|\bstalled\b", re.IGNORECASE)
SWARM_PASS = re.compile(r"\bPASS(?:ED)?\b")
SWARM_GATE = re.compile(r"\bgates?\b", re.IGNORECASE)


def swarm_severity(subject):
    if SWARM_FAIL.search(subject):
        return "warn"
    if SWARM_PASS.search(subject) or SWARM_GATE.search(subject):
        return "info"
    return None


def article_time(date_text):
    try:
        moment = email.utils.parsedate_to_datetime(date_text)
    except (TypeError, ValueError):
        return now_utc()
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=datetime.timezone.utc)
    return moment


def source_swarm():
    if shutil.which("swarm-news") is None:
        return [], {"ok": True, "count": 0, "absent": "swarm-news not installed"}
    result = run_bounded(["swarm-news", "read", SWARM_GROUP, "--last", str(SWARM_LAST)])
    if result.returncode != 0:
        raise RuntimeError(f"swarm-news read exited {result.returncode}: {result.stderr.strip()[:200]}")
    articles = json.loads(result.stdout or "[]")
    cards = []
    for article in articles if isinstance(articles, list) else []:
        if not isinstance(article, dict):
            continue
        subject = str(article.get("subject") or "")
        severity = swarm_severity(subject)
        if severity is None:
            continue
        ref = str(article.get("message_id") or article.get("number") or subject)
        body_lines = [line.strip() for line in str(article.get("body") or "").splitlines() if line.strip()]
        summary = [line[:240] for line in body_lines[:3]]
        if article.get("from"):
            summary.append(f"from {article['from']}")
        summary = summary or [subject[:240] or "swarm event"]
        raw = {
            "schema_version": SCHEMA_VERSION,
            "id": origin_id("swarm-gate", ref),
            "kind": "swarm-gate",
            "title": subject[:120] or "swarm event",
            "summary": summary,
            "severity": severity,
            "project": SWARM_GROUP,
            "created_at": rfc3339(article_time(article.get("date"))),
            "proof_status": "failed" if severity == "warn" else "verified",
            "actions": {"approve_cmd": [], "jump_target": ""},
        }
        cards.append(normalize_card(raw, "swarm", source_ref=article.get("number")))
    return cards, {"ok": True, "count": len(cards)}


def source_doctor():
    if shutil.which("onix-doctor") is None:
        return [], {"ok": True, "count": 0, "absent": "onix-doctor not installed"}
    # onix-doctor exits 1 on warnings and 2 on failures; stdout is the report.
    result = run_bounded(["onix-doctor", "--json"])
    report = json.loads(result.stdout)
    host = str(report.get("host") or os.uname().nodename)
    day = now_utc().strftime("%Y-%m-%d")
    cards = []
    for check in report.get("checks", []):
        status = check.get("status")
        if status not in ("warn", "fail"):
            continue
        name = str(check.get("name") or "check")
        raw = {
            "schema_version": SCHEMA_VERSION,
            # The day keeps a dismissal from hiding tomorrow's recurrence.
            "id": origin_id("health-alert", f"{host}:{name}:{status}:{day}"),
            "kind": "health-alert",
            "title": f"{host}: {name} {'FAIL' if status == 'fail' else 'warning'}",
            "summary": [str(check.get("detail") or f"{name}: {status}")],
            "severity": "critical" if status == "fail" else "warn",
            "project": host,
            "created_at": rfc3339(now_utc()),
            "proof_status": "none",
            "actions": {"approve_cmd": [], "jump_target": ""},
        }
        cards.append(normalize_card(raw, "doctor"))
    return cards, {"ok": True, "count": len(cards)}


SOURCE_FUNCTIONS = {
    "local": source_local,
    "kiln": source_kiln,
    "swarm": source_swarm,
    "doctor": source_doctor,
}


def cached_source(name, refresh):
    """Run one source, serving a fresh cache entry when one exists."""
    ttl = CACHE_TTL_SECONDS.get(name)
    path = cache_path(name) if ttl else None
    if path and not refresh:
        entry = read_json(path, None)
        if isinstance(entry, dict) and time.time() - entry.get("fetched_at", 0) < ttl:
            # The cache is a file too: re-validate every card under this
            # source, so it cannot smuggle in commands or other kinds.
            try:
                raw_cards = entry.get("cards", [])
                if not isinstance(raw_cards, list):
                    raise TypeError("cached cards is not a list")
                cards = [normalize_card(card, name, source_ref=card.get("source_ref"))
                         for card in raw_cards]
            except (CardError, AttributeError, TypeError):
                cards = None
            if cards is not None:
                return cards, dict(entry.get("status", {}), cached=True)
    try:
        cards, status = SOURCE_FUNCTIONS[name]()
    except subprocess.TimeoutExpired:
        return [], {"ok": False, "count": 0, "error": f"timed out after {SOURCE_TIMEOUT:g}s"}
    except (OSError, ValueError, RuntimeError, AttributeError, TypeError) as error:
        return [], {"ok": False, "count": 0, "error": str(error)[:300]}
    if path:
        try:
            write_json_atomic(path, {"fetched_at": time.time(), "cards": cards, "status": status})
        except OSError:
            pass
    return cards, status


def invalidate_cache(source):
    if source in CACHE_TTL_SECONDS:
        try:
            os.unlink(cache_path(source))
        except FileNotFoundError:
            pass


# --- Snoozes -----------------------------------------------------------------

def load_snoozes():
    raw = read_json(snooze_path(), {})
    if not isinstance(raw, dict):
        return {}
    current = now_utc()
    active = {}
    for card_id, until in raw.items():
        moment = parse_time(until)
        if moment is not None and moment > current:
            active[card_id] = until
    return active


def snooze(card_id, minutes):
    snoozes = load_snoozes()
    until = rfc3339(now_utc() + datetime.timedelta(minutes=minutes))
    snoozes[card_id] = until
    write_json_atomic(snooze_path(), snoozes)
    return until


# --- Aggregation -------------------------------------------------------------

def gather(sources=SOURCES, refresh=False):
    """Collect pending cards from every source concurrently."""
    statuses = {}
    collected = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(sources)) as pool:
        futures = {name: pool.submit(cached_source, name, refresh) for name in sources}
        for name in sources:
            cards, status = futures[name].result()
            statuses[name] = status
            collected.extend(cards)
    snoozes = load_snoozes()
    seen = set()
    pending = []
    snoozed = 0
    for card in collected:
        if card["id"] in seen or is_archived(card["id"]):
            continue
        seen.add(card["id"])
        if card["id"] in snoozes:
            snoozed += 1
            continue
        pending.append(card)
    return sort_cards(pending), statuses, snoozed


# --- Actions -----------------------------------------------------------------

def regular_file(path):
    """True when path itself (not a symlink target) is a regular file."""
    try:
        return stat.S_ISREG(os.lstat(path).st_mode)
    except OSError:
        return False


def open_regular(path):
    """Open a regular file for reading without following a final symlink."""
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
    if not stat.S_ISREG(os.fstat(descriptor).st_mode):
        os.close(descriptor)
        raise OSError(f"{path} is not a regular file")
    return descriptor


def file_sha256(path):
    """sha256 of the regular file at path, or None."""
    try:
        descriptor = open_regular(path)
    except OSError:
        return None
    digest = hashlib.sha256()
    try:
        while True:
            chunk = os.read(descriptor, 1 << 20)
            if not chunk:
                return digest.hexdigest()
            digest.update(chunk)
    except OSError:
        return None
    finally:
        os.close(descriptor)


def diff_summary(card):
    path = card.get("diff_path")
    if not path:
        return ""
    files, added, removed = 0, 0, 0
    try:
        with open(open_regular(path), encoding="utf-8", errors="replace") as diff:
            for line in diff:
                if line.startswith("+++ "):
                    files += 1
                elif line.startswith("+") and not line.startswith("+++"):
                    added += 1
                elif line.startswith("-") and not line.startswith("---"):
                    removed += 1
    except OSError:
        return ""
    return f"{files} file(s), +{added} -{removed}"


def bounded_utf8(text, limit):
    """Cut text to at most `limit` UTF-8 bytes without splitting a character."""
    data = text.encode("utf-8")
    if len(data) <= limit:
        return text
    return data[:limit].decode("utf-8", errors="ignore")


def taste_event(card, action, note):
    """One journal event within onix-taste's limits, so it is never skipped.

    Bounds card_id, kind, project, note and diff_summary to onix-taste's UTF-8
    byte limits and guarantees non-empty identifiers (project falls back to
    "general").
    """
    card_id = bounded_utf8(str(card.get("id") or "").strip(), TASTE_LIMITS["card_id"]).strip() or "unknown"
    project = bounded_utf8(str(card.get("project") or "").strip(), TASTE_LIMITS["project"]).strip() or "general"
    kind = bounded_utf8(str(card.get("kind") or "").strip(), TASTE_LIMITS["kind"]).strip() or "unknown"
    return {
        "schema_version": SCHEMA_VERSION,
        "ts": rfc3339(now_utc()),
        "action": action,
        "card_id": card_id,
        "project": project,
        "kind": kind,
        "note": bounded_utf8((note or "").strip(), TASTE_LIMITS["note"]),
        "diff_summary": bounded_utf8(diff_summary(card), TASTE_LIMITS["diff_summary"]),
    }


def record_taste(card, action, note):
    event = taste_event(card, action, note)
    path = taste_path()
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    line = json.dumps(event, sort_keys=True, ensure_ascii=False) + "\n"
    # Match onix-taste's flock + O_APPEND write so concurrent writers stay atomic.
    descriptor = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX)
        os.write(descriptor, line.encode("utf-8"))
    finally:
        os.close(descriptor)


def archive(card, action, note):
    record = dict(public_card(card), resolution={"action": action, "ts": rfc3339(now_utc()), "note": note})
    write_json_atomic(archive_file(card["id"]), record)
    source_path = card.get("_path")
    if source_path and os.path.exists(source_path):
        os.unlink(source_path)
    invalidate_cache(card["source"])


class Outcome:
    def __init__(self, ok, message, resolved, refused=False):
        self.ok = ok
        self.message = message
        self.resolved = resolved
        # The operator did not confirm an approve_cmd; nothing ran.
        self.refused = refused


def shown(text):
    """Text safe to show on a terminal: control and format characters escaped."""
    return "".join(char if char.isprintable() else char.encode("unicode_escape").decode("ascii")
                   for char in str(text))


def approve_plan(card):
    """Describe exactly what approving `card` runs.

    Returns {lines, problem, digest, cwd}: `problem` blocks execution and
    `digest` is the diff's sha256 as shown (None without a diff_path).
    """
    argv = card["actions"]["approve_cmd"]
    worktree = card["worktree_path"]
    cwd = worktree if worktree and os.path.isdir(worktree) else None
    lines = [
        f"card     {shown(card['id'])} ({card['kind']}, source {card['source']}, proof {card['proof_status']})",
        f"title    {shown(card['title'])}",
        f"command  {shown(shlex.join(argv))}",
        f"argv     {len(argv)} element(s), run without a shell:",
    ]
    lines.extend(f"  [{index}] {json.dumps(arg, ensure_ascii=True)}" for index, arg in enumerate(argv))
    if cwd:
        lines.append(f"cwd      {shown(cwd)}")
    else:
        missing = f"; worktree_path {shown(worktree)} is not a directory" if worktree else ""
        lines.append(f"cwd      {shown(os.getcwd())} (the deck's own directory{missing})")
    problem, digest = None, None
    diff = card["diff_path"]
    if diff:
        digest = file_sha256(diff)
        if digest is None:
            problem = f"diff_path {shown(diff)} is not a readable regular file"
            lines.append(f"diff     {shown(diff)} (NOT a readable regular file)")
        else:
            lines.append(f"diff     {shown(diff)}")
            lines.append(f"sha256   {digest}")
            pinned = card["diff_sha256"]
            if not pinned:
                lines.append("pinned   none: the card does not pin the diff's sha256")
            elif pinned == digest:
                lines.append(f"pinned   {pinned} (matches)")
            else:
                problem = f"diff_path no longer matches the card's diff_sha256 {pinned}"
                lines.append(f"pinned   {pinned} (MISMATCH)")
            changes = diff_summary(card)
            if changes:
                lines.append(f"changes  {changes}")
    if card["proof_status"] != "verified":
        lines.append(f"WARNING  proof_status is {card['proof_status']}")
    return {"lines": lines, "problem": problem, "digest": digest, "cwd": cwd}


def kiln_answer(card, text, dry_run):
    argv = ["kiln-fleet", "answer", "--decision", card["source_ref"], "--text", text]
    if dry_run:
        return Outcome(True, "dry-run: would run " + shlex.join(argv), True)
    if shutil.which("kiln-fleet") is None:
        return Outcome(False, "kiln-fleet is not installed", False)
    try:
        result = subprocess.run(argv, capture_output=True, text=True, timeout=15,
                                stdin=subprocess.DEVNULL, check=False)
    except subprocess.TimeoutExpired:
        return Outcome(False, "kiln-fleet answer timed out", False)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()[:200]
        return Outcome(False, f"kiln-fleet answer failed: {detail}", False)
    return Outcome(True, "answered Kiln decision", True)


def resolve(card, action, note, dry_run, run_approve=None, confirm=None):
    """Apply approve/reject/override to one card.

    A kiln-decision is answered through kiln-fleet, and only when the live
    Kiln source loaded it with a decision reference; it never runs a command.
    Any other card's approve_cmd runs through run_approve(argv, cwd) only
    after confirm(plan_lines) returns True for the complete plan.
    """
    if card["kind"] == "kiln-decision" or card["source"] == "kiln":
        if not is_kiln_decision(card):
            return Outcome(False, "refusing a Kiln card without a live decision reference; nothing run", False)
        text = note
        if action == "reject":
            text = "reject: " + note if note else "reject"
        outcome = kiln_answer(card, text or "approve", dry_run)
        if not outcome.ok:
            return outcome
    elif action == "approve" and card["actions"]["approve_cmd"]:
        argv = card["actions"]["approve_cmd"]
        plan = approve_plan(card)
        if plan["problem"]:
            return Outcome(False, f"{plan['problem']}; nothing run, card kept", False)
        if dry_run:
            return Outcome(True, "\n".join(["dry-run: would run " + shown(shlex.join(argv))] + plan["lines"]), True)
        if confirm is None or not confirm(plan["lines"]):
            return Outcome(False, "approve not confirmed; nothing run, card kept", False, refused=True)
        if card["diff_path"] and file_sha256(card["diff_path"]) != plan["digest"]:
            return Outcome(False, "diff_path changed after confirmation; nothing run, card kept", False)
        try:
            status = run_approve(argv, plan["cwd"])
        except OSError as error:
            return Outcome(False, f"approve command failed to start: {error}", False)
        if status != 0:
            return Outcome(False, f"approve command exited {status}; card kept", False)
    if dry_run:
        return Outcome(True, f"dry-run: would log {action} and archive {card['id']}", True)
    record_taste(card, action, note)
    archive(card, action, note)
    past = {"approve": "approved", "reject": "rejected", "override": "overrode"}[action]
    return Outcome(True, f"{past} {card['title'][:60]}", True)


def run_attached(argv, cwd):
    return subprocess.run(argv, cwd=cwd, check=False).returncode


def detach(argv, cwd=None):
    subprocess.Popen(argv, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, start_new_session=True)


def jump_argv(card):
    """Translate a card's jump target (or worktree) into a detached command."""
    target = card["actions"]["jump_target"].strip()
    worktree = card["worktree_path"]
    if not target:
        if worktree and os.path.isdir(worktree):
            return terminal_dir_argv(os.path.abspath(worktree))
        return None
    scheme, _, rest = target.partition(":")
    if target.startswith(("http://", "https://")):
        return ["xdg-open", target]
    if scheme == "kiln":
        if shutil.which("kiln-cockpit-gui"):
            return ["kiln-cockpit-gui"]
        server = os.environ.get("KILN_FLEET_SERVER") or ""
        return ["xdg-open", server] if server.startswith(("http://", "https://")) else None
    if scheme == "rex":
        host, sep, session = rest.partition("/")
        if sep:
            host = host or "local"
            if not session or host.startswith("-") or session.startswith("-"):
                return None
        else:
            host = rest or "local"
            if host.startswith("-"):
                return None
        if shutil.which("rex-niri"):
            return ["rex-niri", "open", host, session] if sep else ["rex-niri", "open", host]
        return terminal_exec_argv("rex") if host == "local" else terminal_exec_argv("rex", "-S", host)
    if scheme == "herdr":
        sep = "/" if "/" in rest else "#" if "#" in rest else ""
        if sep:
            machine, _, session = rest.partition(sep)
            if not machine or not session or machine.startswith("-") or session.startswith("-"):
                return None
            return terminal_exec_argv("herdr", "--remote", machine, "--session", session)
        if not rest or rest.startswith("-"):
            return None
        return terminal_exec_argv("herdr", "session", "attach", rest)
    if scheme == "window":
        if not rest.isdigit():
            return None
        return ["niri", "msg", "action", "focus-window", "--id", rest]
    if scheme == "repo":
        path = os.path.abspath(os.path.expanduser(rest))
        if not rest or not os.path.isdir(path):
            return None
        return terminal_dir_argv(path)
    if target.startswith(("/", "~")):
        path = os.path.abspath(os.path.expanduser(target))
        if os.path.isdir(path):
            return terminal_dir_argv(path)
    return None


def diff_argv(card):
    path = card["diff_path"]
    if path and regular_file(path):
        # "--" keeps a path that starts with "-" from reading as an option.
        if shutil.which("bat"):
            return ["bat", "--paging=always", "--language=diff", "--", path], None
        pager_argv = shlex.split(os.environ.get("PAGER") or "") or ["less"]
        return pager_argv + ["--", path], None
    worktree = card["worktree_path"]
    if worktree and os.path.isdir(worktree) and shutil.which("tuicr"):
        return ["tuicr", "--working-tree"], worktree
    return None, None


# --- TUI ---------------------------------------------------------------------

VOICE = object()


class Deck:
    def __init__(self, screen, cards, statuses, args):
        self.screen = screen
        self.cards = cards
        self.statuses = statuses
        self.args = args
        self.index = 0
        self.message = self.source_problems()
        self.colors = {}

    def source_problems(self):
        problems = [f"{name}: {status['error']}" for name, status in self.statuses.items() if status.get("error")]
        return "sources degraded — " + "; ".join(problems) if problems else ""

    def setup_colors(self):
        curses.curs_set(0)
        if not curses.has_colors():
            return
        curses.use_default_colors()
        for number, (name, color) in enumerate(
            (("critical", curses.COLOR_RED), ("warn", curses.COLOR_YELLOW),
             ("info", curses.COLOR_CYAN), ("accent", curses.COLOR_GREEN)), start=1):
            curses.init_pair(number, color, -1)
            self.colors[name] = curses.color_pair(number)

    def color(self, name):
        return self.colors.get(name, 0)

    def put(self, row, col, text, attr=0):
        height, width = self.screen.getmaxyx()
        if 0 <= row < height and col < width:
            self.screen.addnstr(row, col, text, max(0, width - col - 1), attr)

    def draw(self):
        self.screen.erase()
        height, width = self.screen.getmaxyx()
        dry = "  [dry-run]" if self.args.dry_run else ""
        err_count = len(source_errors(self.statuses))
        err_tag = f"  [{err_count} source error(s)]" if err_count else ""
        self.put(0, 0, f" onix-deck  {len(self.cards)} card(s){err_tag}{dry}", curses.A_BOLD)
        list_rows = max(3, min(len(self.cards), (height - 4) // 2))
        top = min(max(0, self.index - list_rows + 1), max(0, len(self.cards) - list_rows))
        for offset, card in enumerate(self.cards[top:top + list_rows]):
            position = top + offset
            marker = {"critical": "!!", "warn": " !", "info": " ·"}[card["severity"]]
            line = f"{marker} {card['kind']:<15} {shown(card['title'])}"
            age = age_label(card["created_at"])
            attr = self.color(card["severity"])
            if position == self.index:
                attr |= curses.A_REVERSE
            self.put(1 + offset, 0, line.ljust(width - len(age) - 3)[:width - len(age) - 3] + " " + age, attr)
        row = 2 + list_rows
        card = self.cards[self.index]
        self.put(row, 0, "─" * (width - 1))
        row += 1
        details = [shown(card["title"])]
        details.append(f"project {shown(card['project'] or '-')} · source {card['source']} · proof {card['proof_status']} · {card['created_at']}")
        details.extend("  " + shown(line) for line in card["summary"])
        if card["diff_path"]:
            details.append(f"diff     {shown(card['diff_path'])}")
        if card["worktree_path"]:
            details.append(f"worktree {shown(card['worktree_path'])}")
        if card["actions"]["approve_cmd"]:
            details.append("approve  $ " + shown(shlex.join(card["actions"]["approve_cmd"])))
        if card["actions"]["jump_target"]:
            details.append(f"jump     {shown(card['actions']['jump_target'])}")
        for number, line in enumerate(details):
            if row >= height - 2:
                break
            self.put(row, 0, line, curses.A_BOLD if number == 0 else 0)
            row += 1
        if self.message:
            self.put(height - 2, 0, shown(self.message), self.color("accent"))
        self.put(height - 1, 0, " j/k move  a approve  r reject  v voice  o override  d diff  ⏎ jump  s snooze  g refresh  q quit",
                 curses.A_DIM)
        self.screen.refresh()

    def prompt(self, label, default="", allow_voice=False):
        """Read one line at the bottom; Esc cancels, Tab asks for voice."""
        text = default
        curses.curs_set(1)
        try:
            while True:
                height, width = self.screen.getmaxyx()
                hint = "  (Tab: voice)" if allow_voice and not text else ""
                self.screen.move(height - 2, 0)
                self.screen.clrtoeol()
                self.put(height - 2, 0, f"{label}{text}{hint}", self.color("accent"))
                self.screen.move(height - 2, min(width - 2, len(label) + len(text)))
                self.screen.refresh()
                key = self.screen.get_wch()
                if key in ("\n", "\r", curses.KEY_ENTER):
                    return text
                if key == "\x1b":
                    return None
                if key == "\t" and allow_voice:
                    return VOICE
                if key in (curses.KEY_BACKSPACE, "\x7f", "\b"):
                    text = text[:-1]
                elif key == "\x15":
                    text = ""
                elif isinstance(key, str) and key.isprintable():
                    text += key
        finally:
            curses.curs_set(0)

    def voice_note(self):
        earwig = shutil.which("earwig")
        recorder = shutil.which("pw-record")
        if earwig is None or recorder is None:
            self.message = "voice notes need earwig and pw-record"
            return None
        runtime = os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()
        handle, wav = tempfile.mkstemp(dir=runtime, prefix="onix-deck-", suffix=".wav")
        os.close(handle)
        try:
            process = subprocess.Popen(
                [recorder, "--rate", "16000", "--channels", "1", "--format", "s16", wav],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            height, _ = self.screen.getmaxyx()
            self.screen.move(height - 2, 0)
            self.screen.clrtoeol()
            self.put(height - 2, 0, "● recording — press any key to stop", self.color("critical"))
            self.screen.refresh()
            self.screen.get_wch()
            process.send_signal(signal.SIGINT)
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
            self.put(height - 2, 0, "transcribing…".ljust(40), self.color("accent"))
            self.screen.refresh()
            try:
                result = subprocess.run([earwig, "transcribe", wav], capture_output=True, text=True,
                                        timeout=120, stdin=subprocess.DEVNULL, check=False)
            except subprocess.TimeoutExpired:
                self.message = "transcription timed out"
                return None
            text = " ".join(line.strip() for line in result.stdout.splitlines() if line.strip())
            if not text:
                self.message = "no speech recognized"
                return None
            return text
        finally:
            os.unlink(wav)

    def note(self, label, required):
        while True:
            value = self.prompt(label, allow_voice=True)
            if value is VOICE:
                spoken = self.voice_note()
                if spoken is None:
                    return None
                value = self.prompt(label, default=spoken)
            if value is None:
                return None
            value = value.strip()
            if value or not required:
                return value
            self.message = "a note is required"

    def suspended(self, function):
        curses.def_prog_mode()
        curses.endwin()
        try:
            return function()
        finally:
            curses.reset_prog_mode()
            self.screen.refresh()

    def run_approve(self, argv, cwd):
        def execute():
            print("$ " + shown(shlex.join(argv)) + (f"   (in {shown(cwd)})" if cwd else ""), flush=True)
            status = run_attached(argv, cwd)
            input(f"\nexit {status} — press Enter to return to the deck ")
            return status
        return self.suspended(execute)

    def confirm_plan(self, plan):
        """Show the full plan on the plain terminal, untruncated, and ask."""
        def ask():
            print("\nonix-deck: approving runs exactly this command:\n")
            for line in plan:
                print("  " + line)
            try:
                answer = input("\nRun it? [y/N] ")
            except EOFError:
                return False
            return answer.strip().lower() in ("y", "yes")
        return self.suspended(ask)

    def drop_current(self):
        del self.cards[self.index]
        self.index = min(self.index, len(self.cards) - 1)

    def act(self, action, note):
        card = self.cards[self.index]
        outcome = resolve(card, action, note, self.args.dry_run, self.run_approve, self.confirm_plan)
        self.message = outcome.message.splitlines()[0]
        if outcome.resolved:
            self.drop_current()

    def approve(self):
        card = self.cards[self.index]
        if card["kind"] == "kiln-decision" or card["source"] == "kiln":
            if not is_kiln_decision(card):
                self.message = "refusing a Kiln card without a live decision reference"
                return
            answer = self.prompt("answer › ", default="approve")
            if answer is None or not answer.strip():
                return
            self.act("approve", answer.strip())
            return
        self.act("approve", "")

    def reject(self, voice_first=False):
        if voice_first:
            spoken = self.voice_note()
            if spoken is None:
                return
            note = self.prompt("reject note › ", default=spoken)
            note = note.strip() if note else None
        else:
            note = self.note("reject note › ", required=False)
        if note is None:
            self.message = "reject cancelled"
            return
        self.act("reject", note)

    def override(self):
        note = self.note("override (what to do instead) › ", required=True)
        if note is None:
            self.message = "override cancelled"
            return
        self.act("override", note)

    def snooze_current(self):
        card = self.cards[self.index]
        if self.args.dry_run:
            self.message = f"dry-run: would snooze {card['id']} for {SNOOZE_MINUTES}m"
        else:
            until = snooze(card["id"], SNOOZE_MINUTES)
            self.message = f"snoozed until {until}"
        self.drop_current()

    def inspect(self):
        argv, cwd = diff_argv(self.cards[self.index])
        if argv is None:
            self.message = "no diff_path or worktree to inspect"
            return
        try:
            self.suspended(lambda: run_attached(argv, cwd))
        except OSError as error:
            self.message = f"diff viewer failed: {error}"

    def jump(self):
        argv = jump_argv(self.cards[self.index])
        if argv is None:
            self.message = "no jump target"
            return
        try:
            detach(argv)
            self.message = "jumped: " + shlex.join(argv)
        except OSError as error:
            self.message = f"jump failed: {error}"

    def refresh(self):
        self.message = "refreshing…"
        self.draw()
        self.cards, self.statuses, _ = gather(self.args.sources, refresh=True)
        self.index = min(self.index, max(0, len(self.cards) - 1))
        self.message = self.source_problems() or "refreshed"

    def loop(self):
        self.setup_colors()
        while self.cards:
            self.draw()
            key = self.screen.get_wch()
            self.message = ""
            if key in ("q", "\x1b"):
                return
            if key in ("j", curses.KEY_DOWN):
                self.index = min(len(self.cards) - 1, self.index + 1)
            elif key in ("k", curses.KEY_UP):
                self.index = max(0, self.index - 1)
            elif key == "a":
                self.approve()
            elif key == "r":
                self.reject()
            elif key == "v":
                self.reject(voice_first=True)
            elif key == "o":
                self.override()
            elif key == "d":
                self.inspect()
            elif key in ("\n", "\r", curses.KEY_ENTER):
                self.jump()
            elif key == "s":
                self.snooze_current()
            elif key == "g":
                self.refresh()


def source_errors(statuses):
    """Names of the sources that failed, mapped to their errors."""
    return {name: status.get("error") or "failed"
            for name, status in statuses.items() if not status.get("ok", True)}


def empty_deck_text(statuses):
    """Say "inbox zero" only when every source answered."""
    errors = source_errors(statuses)
    if not errors:
        return "inbox zero"
    return f"no pending cards, but {len(errors)} source(s) failed: {', '.join(sorted(errors))}"


def run_tui(args):
    cards, statuses, _ = gather(args.sources, refresh=args.refresh)
    if not cards:
        print("onix-deck: " + empty_deck_text(statuses))
        return 1 if source_errors(statuses) else 0
    os.environ.setdefault("ESCDELAY", "25")

    def session(screen):
        deck = Deck(screen, cards, statuses, args)
        deck.loop()
        return len(deck.cards), deck.statuses

    remaining, statuses = curses.wrapper(session)
    print(f"onix-deck: {remaining} card(s) left" if remaining else "onix-deck: " + empty_deck_text(statuses))
    return 0


# --- CLI ---------------------------------------------------------------------

def print_list(cards, statuses, snoozed, as_json, total=None):
    if as_json:
        print(json.dumps({
            "schema_version": SCHEMA_VERSION,
            "generated_at": rfc3339(now_utc()),
            "count": len(cards),
            "total": len(cards) if total is None else total,
            "snoozed": snoozed,
            "source_errors": len(source_errors(statuses)),
            "sources": statuses,
            "cards": [public_card(card) for card in cards],
        }, indent=2, ensure_ascii=False))
        return
    if not cards:
        print(empty_deck_text(statuses))
    for card in cards:
        project = f" [{shown(card['project'])}]"
        print(f"{card['severity']:<8} {card['kind']:<15} {shown(card['title'])}{project} ({age_label(card['created_at'])})")
    for name, error in source_errors(statuses).items():
        print(f"source {name}: {error}", file=sys.stderr)


def print_count(cards, statuses, as_json):
    errors = source_errors(statuses)
    if not as_json:
        print(len(cards))
        for name, error in errors.items():
            print(f"source {name}: {error}", file=sys.stderr)
        return
    counts = {severity: 0 for severity in SEVERITIES}
    for card in cards:
        counts[card["severity"]] += 1
    print(json.dumps(dict(count=len(cards), source_errors=len(errors), **counts)))


def find_card(cards, card_id):
    for card in cards:
        if card["id"] == card_id:
            return card
    return None


def run_action(args):
    card_id = args.approve or args.reject or args.override or args.snooze
    cards, _, _ = gather(args.sources, refresh=args.refresh)
    card = find_card(cards, card_id)
    if card is None:
        print(f"onix-deck: no pending card {card_id!r}", file=sys.stderr)
        return 2
    if args.snooze:
        if args.dry_run:
            print(f"dry-run: would snooze {card_id} for {args.minutes}m")
        else:
            print(f"snoozed {card_id} until {snooze(card_id, args.minutes)}")
        return 0
    action = "approve" if args.approve else "reject" if args.reject else "override"
    note = args.note or ""
    if action in ("reject", "override") and not note:
        print(f"onix-deck: --{action} needs --note", file=sys.stderr)
        return 2
    if action == "approve" and is_kiln_decision(card) and not note:
        note = "approve"

    def confirm(plan):
        print("onix-deck: approving runs exactly this command:", file=sys.stderr)
        for line in plan:
            print("  " + line, file=sys.stderr)
        if not args.yes:
            print("onix-deck: pass --yes to run it", file=sys.stderr)
        return args.yes

    outcome = resolve(card, action, note, args.dry_run, run_attached, confirm)
    print(outcome.message, file=sys.stdout if outcome.ok else sys.stderr)
    if outcome.refused:
        return 2
    return 0 if outcome.ok else 1


def spawn(args):
    cards, statuses, _ = gather(args.sources, refresh=args.refresh)
    if not cards:
        text = empty_deck_text(statuses)
        if shutil.which("notify-send"):
            urgency = "normal" if source_errors(statuses) else "low"
            detach(["notify-send", "-a", "onix-deck", "-u", urgency, "onix-deck", text])
        print("onix-deck: " + text)
        return 0
    deck = os.environ.get("ONIX_DECK_SELF") or shutil.which("onix-deck") or os.path.abspath(sys.argv[0])
    argv = terminal_exec_argv(deck, app_id="onix-deck", title="onix-deck")
    if args.dry_run:
        argv.append("--dry-run")
    detach(argv)
    return 0


def parse_args(argv):
    parser = argparse.ArgumentParser(prog="onix-deck", description="Ephemeral decision deck.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--list", action="store_true", help="print pending cards")
    mode.add_argument("--count", action="store_true", help="print the pending card count")
    mode.add_argument("--spawn", action="store_true", help="open the deck in a new terminal")
    mode.add_argument("--approve", metavar="ID")
    mode.add_argument("--reject", metavar="ID")
    mode.add_argument("--override", metavar="ID")
    mode.add_argument("--snooze", metavar="ID")
    parser.add_argument("--json", action="store_true", help="JSON output for --list/--count")
    parser.add_argument("--note", help="note for --approve/--reject/--override")
    parser.add_argument("--minutes", type=int, default=SNOOZE_MINUTES, help="snooze length")
    parser.add_argument("--yes", action="store_true", help="allow --approve to run approve_cmd")
    parser.add_argument("--dry-run", action="store_true", help="change nothing; report the plan")
    parser.add_argument("--refresh", action="store_true", help="bypass the per-source cache")
    parser.add_argument("--sources", default=",".join(SOURCES), help="comma-separated sources")
    parser.add_argument("--since", metavar="RFC3339", help="only cards created at or after this time")
    args = parser.parse_args(argv)
    names = [name.strip() for name in args.sources.split(",") if name.strip()]
    unknown = sorted(set(names) - set(SOURCES))
    if unknown or not names:
        parser.error(f"--sources takes a subset of {','.join(SOURCES)}")
    args.sources = tuple(dict.fromkeys(names))
    if args.json and not (args.list or args.count):
        parser.error("--json applies to --list and --count")
    if args.since is not None:
        if not (args.list or args.count):
            parser.error("--since applies to --list and --count")
        since = parse_time(args.since)
        if since is None:
            parser.error(f"--since {args.since!r} is not RFC 3339")
        args.since = since
    return args


def main(argv):
    args = parse_args(argv)
    if args.count or args.list:
        cards, statuses, snoozed = gather(args.sources, refresh=args.refresh)
        total = len(cards)
        if args.since is not None:
            cards = [card for card in cards if parse_time(card["created_at"]) >= args.since]
        if args.count:
            print_count(cards, statuses, args.json)
        else:
            print_list(cards, statuses, snoozed, args.json, total)
        return 0
    if args.spawn:
        return spawn(args)
    if args.approve or args.reject or args.override or args.snooze:
        return run_action(args)
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        cards, statuses, snoozed = gather(args.sources, refresh=args.refresh)
        print_list(cards, statuses, snoozed, False)
        return 0
    return run_tui(args)


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
