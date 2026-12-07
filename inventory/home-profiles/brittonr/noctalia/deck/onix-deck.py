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

Jump targets: kiln (Kiln cockpit), rex[:HOST], herdr:SESSION,
herdr:SSH-TARGET/SESSION, window:NIRI-ID, repo:PATH, a directory, or an
http(s) URL. Without one, Enter opens a terminal in worktree_path.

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
import hashlib
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time

SCHEMA_VERSION = 1
KINDS = ("speculative-fix", "kiln-decision", "swarm-gate", "sketch-cairn", "health-alert")
SEVERITIES = ("critical", "warn", "info")
PROOF_STATUSES = ("verified", "pending", "failed", "none")
SOURCES = ("local", "kiln", "swarm", "doctor")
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


def normalize_card(raw, source, source_ref=None, path=None):
    """Validate a card against the shared schema and fill optional fields."""
    if not isinstance(raw, dict):
        raise CardError("card is not a JSON object")
    if raw.get("schema_version") != SCHEMA_VERSION:
        raise CardError(f"unsupported schema_version {raw.get('schema_version')!r}")
    card_id = raw.get("id")
    if not isinstance(card_id, str) or not card_id:
        raise CardError("card has no id")
    kind = raw.get("kind")
    if kind not in KINDS:
        raise CardError(f"unknown kind {kind!r}")
    title = raw.get("title")
    if not isinstance(title, str) or not title:
        raise CardError("card has no title")
    summary = raw.get("summary", [])
    if isinstance(summary, str):
        summary = [summary]
    if not isinstance(summary, list) or not all(isinstance(line, str) for line in summary):
        raise CardError("summary must be a list of strings")
    severity = raw.get("severity", "info")
    if severity not in SEVERITIES:
        raise CardError(f"unknown severity {severity!r}")
    proof = raw.get("proof_status", "none")
    if proof not in PROOF_STATUSES:
        raise CardError(f"unknown proof_status {proof!r}")
    actions = raw.get("actions") or {}
    if not isinstance(actions, dict):
        raise CardError("actions must be an object")
    approve_cmd = actions.get("approve_cmd") or []
    if not isinstance(approve_cmd, list) or not all(isinstance(arg, str) for arg in approve_cmd):
        raise CardError("actions.approve_cmd must be an argv list of strings")
    jump_target = actions.get("jump_target") or ""
    if not isinstance(jump_target, str):
        raise CardError("actions.jump_target must be a string")
    created_at = raw.get("created_at")
    if parse_time(created_at) is None:
        raise CardError(f"created_at {created_at!r} is not RFC 3339")
    card = {
        "schema_version": SCHEMA_VERSION,
        "id": card_id,
        "kind": kind,
        "title": title,
        "summary": summary,
        "severity": severity,
        "project": str(raw.get("project") or ""),
        "created_at": created_at,
        "proof_status": proof,
        "diff_path": str(raw.get("diff_path") or ""),
        "worktree_path": str(raw.get("worktree_path") or ""),
        "actions": {"approve_cmd": approve_cmd, "jump_target": jump_target},
        "source": source,
    }
    if source_ref is not None:
        card["source_ref"] = source_ref
    if path is not None:
        card["_path"] = path
    return card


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
            "id": f"kiln-decision:{identity}",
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
        raw = {
            "schema_version": SCHEMA_VERSION,
            "id": f"swarm-gate:{ref}",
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
            "id": f"health-alert:{host}:{name}:{status}:{day}",
            "kind": "health-alert",
            "title": f"{host}: {name} {'FAIL' if status == 'fail' else 'warning'}",
            "summary": [str(check.get("detail") or "")],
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
            status = dict(entry.get("status", {}), cached=True)
            return entry.get("cards", []), status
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

def diff_summary(card):
    path = card.get("diff_path")
    if not path or not os.path.isfile(path):
        return ""
    files, added, removed = 0, 0, 0
    try:
        with open(path, encoding="utf-8", errors="replace") as diff:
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


def record_taste(card, action, note):
    event = {
        "schema_version": SCHEMA_VERSION,
        "ts": rfc3339(now_utc()),
        "action": action,
        "card_id": card["id"],
        "project": card["project"],
        "kind": card["kind"],
        "note": note,
        "diff_summary": diff_summary(card),
    }
    path = taste_path()
    os.makedirs(os.path.dirname(path), exist_ok=True)
    line = json.dumps(event, sort_keys=True, ensure_ascii=False) + "\n"
    # One O_APPEND write per event keeps concurrent writers line-atomic.
    descriptor = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
    try:
        os.write(descriptor, line.encode())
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
    def __init__(self, ok, message, resolved):
        self.ok = ok
        self.message = message
        self.resolved = resolved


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


def resolve(card, action, note, dry_run, run_approve=None):
    """Apply approve/reject/override to one card.

    run_approve(argv, cwd) executes an approve_cmd and returns its exit
    status; it is only called for approvals of cards that carry one.
    """
    if card["kind"] == "kiln-decision" and card.get("source_ref"):
        text = note
        if action == "reject":
            text = "reject: " + note if note else "reject"
        outcome = kiln_answer(card, text or "approve", dry_run)
        if not outcome.ok:
            return outcome
    elif action == "approve" and card["actions"]["approve_cmd"]:
        argv = card["actions"]["approve_cmd"]
        cwd = card["worktree_path"] if os.path.isdir(card["worktree_path"]) else None
        if dry_run:
            return Outcome(True, "dry-run: would run " + shlex.join(argv) + (f" in {cwd}" if cwd else ""), True)
        try:
            status = run_approve(argv, cwd)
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
            return [TERMINAL, "--directory", worktree]
        return None
    scheme, _, rest = target.partition(":")
    if target.startswith(("http://", "https://")):
        return ["xdg-open", target]
    if scheme == "kiln":
        if shutil.which("kiln-cockpit-gui"):
            return ["kiln-cockpit-gui"]
        server = os.environ.get("KILN_FLEET_SERVER")
        return ["xdg-open", server] if server else None
    if scheme == "rex":
        return [TERMINAL, "rex", "-S", rest] if rest else [TERMINAL, "rex"]
    if scheme == "herdr":
        machine, slash, session = rest.partition("/")
        if slash:
            return [TERMINAL, "herdr", "--remote", machine, "--session", session]
        return [TERMINAL, "herdr", "session", "attach", rest]
    if scheme == "window":
        return ["niri", "msg", "action", "focus-window", "--id", rest]
    if scheme == "repo":
        return [TERMINAL, "--directory", os.path.expanduser(rest)]
    if target.startswith(("/", "~")) and os.path.isdir(os.path.expanduser(target)):
        return [TERMINAL, "--directory", os.path.expanduser(target)]
    return None


def diff_argv(card):
    path = card["diff_path"]
    if path and os.path.isfile(path):
        if shutil.which("bat"):
            return ["bat", "--paging=always", "--language=diff", path], None
        pager = os.environ.get("PAGER") or "less"
        return shlex.split(pager) + [path], None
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
        self.put(0, 0, f" onix-deck  {len(self.cards)} card(s){dry}", curses.A_BOLD)
        list_rows = max(3, min(len(self.cards), (height - 4) // 2))
        top = min(max(0, self.index - list_rows + 1), max(0, len(self.cards) - list_rows))
        for offset, card in enumerate(self.cards[top:top + list_rows]):
            position = top + offset
            marker = {"critical": "!!", "warn": " !", "info": " ·"}[card["severity"]]
            line = f"{marker} {card['kind']:<15} {card['title']}"
            age = age_label(card["created_at"])
            attr = self.color(card["severity"])
            if position == self.index:
                attr |= curses.A_REVERSE
            self.put(1 + offset, 0, line.ljust(width - len(age) - 3)[:width - len(age) - 3] + " " + age, attr)
        row = 2 + list_rows
        card = self.cards[self.index]
        self.put(row, 0, "─" * (width - 1))
        row += 1
        details = [f"{card['title']}"]
        details.append(f"project {card['project'] or '-'} · source {card['source']} · proof {card['proof_status']} · {card['created_at']}")
        details.extend("  " + line for line in card["summary"])
        if card["diff_path"]:
            details.append(f"diff     {card['diff_path']}")
        if card["worktree_path"]:
            details.append(f"worktree {card['worktree_path']}")
        if card["actions"]["approve_cmd"]:
            details.append("approve  $ " + shlex.join(card["actions"]["approve_cmd"]))
        if card["actions"]["jump_target"]:
            details.append(f"jump     {card['actions']['jump_target']}")
        for number, line in enumerate(details):
            if row >= height - 2:
                break
            self.put(row, 0, line, curses.A_BOLD if number == 0 else 0)
            row += 1
        if self.message:
            self.put(height - 2, 0, self.message, self.color("accent"))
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

    def confirm(self, question):
        answer = self.prompt(f"{question} [y/N] ")
        return answer is not None and answer.strip().lower() in ("y", "yes")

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
            print("$ " + shlex.join(argv) + (f"   (in {cwd})" if cwd else ""), flush=True)
            status = run_attached(argv, cwd)
            input(f"\nexit {status} — press Enter to return to the deck ")
            return status
        return self.suspended(execute)

    def drop_current(self):
        del self.cards[self.index]
        self.index = min(self.index, len(self.cards) - 1)

    def act(self, action, note):
        card = self.cards[self.index]
        outcome = resolve(card, action, note, self.args.dry_run, self.run_approve)
        self.message = outcome.message
        if outcome.resolved:
            self.drop_current()

    def approve(self):
        card = self.cards[self.index]
        if card["kind"] == "kiln-decision":
            answer = self.prompt("answer › ", default="approve")
            if answer is None or not answer.strip():
                return
            self.act("approve", answer.strip())
            return
        argv = card["actions"]["approve_cmd"]
        if argv:
            warning = "proof FAILED — " if card["proof_status"] == "failed" else ""
            if not self.confirm(f"{warning}run {shlex.join(argv)[:80]}?"):
                self.message = "approve cancelled"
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


def run_tui(args):
    cards, statuses, _ = gather(args.sources, refresh=args.refresh)
    if not cards:
        print("onix-deck: inbox zero")
        return 0
    os.environ.setdefault("ESCDELAY", "25")

    def session(screen):
        deck = Deck(screen, cards, statuses, args)
        deck.loop()
        return len(deck.cards)

    remaining = curses.wrapper(session)
    print(f"onix-deck: {remaining} card(s) left" if remaining else "onix-deck: inbox zero")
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
            "sources": statuses,
            "cards": [public_card(card) for card in cards],
        }, indent=2, ensure_ascii=False))
        return
    if not cards:
        print("inbox zero")
    for card in cards:
        project = f" [{card['project']}]" if card["project"] else ""
        print(f"{card['severity']:<8} {card['kind']:<15} {card['title']}{project} ({age_label(card['created_at'])})")
    for name, status in statuses.items():
        if status.get("error"):
            print(f"source {name}: {status['error']}", file=sys.stderr)


def print_count(cards, as_json):
    if not as_json:
        print(len(cards))
        return
    counts = {severity: 0 for severity in SEVERITIES}
    for card in cards:
        counts[card["severity"]] += 1
    print(json.dumps(dict(count=len(cards), **counts)))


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
    if action == "approve" and card["kind"] == "kiln-decision" and not note:
        note = "approve"
    if action == "approve" and card["actions"]["approve_cmd"] and not (args.yes or args.dry_run):
        print("onix-deck: approving runs " + shlex.join(card["actions"]["approve_cmd"]) + "; pass --yes", file=sys.stderr)
        return 2
    outcome = resolve(card, action, note, args.dry_run, run_attached)
    print(outcome.message, file=sys.stdout if outcome.ok else sys.stderr)
    return 0 if outcome.ok else 1


def spawn(args):
    cards, _, _ = gather(args.sources, refresh=args.refresh)
    if not cards:
        if shutil.which("notify-send"):
            detach(["notify-send", "-a", "onix-deck", "-u", "low", "onix-deck", "Inbox zero"])
        print("onix-deck: inbox zero")
        return 0
    deck = os.environ.get("ONIX_DECK_SELF") or shutil.which("onix-deck") or os.path.abspath(sys.argv[0])
    argv = [TERMINAL, "--class", "onix-deck", "--title", "onix-deck", deck]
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
            print_count(cards, args.json)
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
