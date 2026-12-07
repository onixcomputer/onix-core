"""onix-taste: record, summarize, distill, and recall engineering taste signals.

Journal: $XDG_STATE_HOME/onix-mneme/taste-events.jsonl, one schema_version 1
event per line. Distilled rules are imported into mneme as one AsciiDoc
document per project (scope project:<name>) and proposed as schema-v1
Decision Cards in $XDG_STATE_HOME/onix-deck/cards/.
"""

import argparse
import collections
import datetime
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import uuid
from pathlib import Path

import mneme_bridge

SCHEMA_VERSION = 1
ACTIONS = ("approve", "reject", "override")
NEGATIVE = ("reject", "override")
EVENT_FIELDS = ("schema_version", "ts", "action", "card_id", "project", "kind", "note", "diff_summary")
MAX_FIELD_BYTES = {"card_id": 128, "project": 128, "kind": 64, "note": 2000, "diff_summary": 4000}
TS_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$")
WORD_RE = re.compile(r"[a-z0-9_][a-z0-9_.-]{2,}")
SLUG_RE = re.compile(r"[^a-z0-9_-]+")
STOPWORDS = frozenset("the and for why did was were with that this from into what when how are not "
                      "have has had our you can should would its it's".split())


class TasteError(ValueError):
    pass


def journal_path():
    return mneme_bridge.state_dir() / "taste-events.jsonl"


def distill_state_path():
    return mneme_bridge.state_dir() / "distilled.json"


def pending_proposals_path():
    return mneme_bridge.state_dir() / "pending-proposals.json"


def artifacts_dir():
    return mneme_bridge.state_dir() / "artifacts"


def project_slug(project):
    slug = SLUG_RE.sub("-", project.strip().lower()).strip("-_")
    return slug[:48] or "inbox"


def parse_ts(value):
    if not isinstance(value, str) or not TS_RE.match(value):
        raise TasteError(f"ts must be RFC 3339: {value!r}")
    return datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))


def validate_event(event):
    if not isinstance(event, dict):
        raise TasteError("event must be an object")
    if set(event) != set(EVENT_FIELDS):
        missing = sorted(set(EVENT_FIELDS) - set(event))
        extra = sorted(set(event) - set(EVENT_FIELDS))
        raise TasteError(f"event fields mismatch: missing={missing} extra={extra}")
    if event["schema_version"] != SCHEMA_VERSION:
        raise TasteError(f"unsupported schema_version {event['schema_version']!r}")
    parse_ts(event["ts"])
    if event["action"] not in ACTIONS:
        raise TasteError(f"action must be one of {ACTIONS}")
    for field, limit in MAX_FIELD_BYTES.items():
        value = event[field]
        if not isinstance(value, str):
            raise TasteError(f"{field} must be a string")
        if len(value.encode()) > limit:
            raise TasteError(f"{field} exceeds {limit} bytes")
    for field in ("card_id", "project", "kind"):
        if not event[field].strip():
            raise TasteError(f"{field} must be non-empty")
    return event


def read_events(project=None, since_days=None, now=None):
    path = journal_path()
    if not path.exists():
        return []
    cutoff = None
    if since_days is not None:
        cutoff = (now or mneme_bridge.utc_now()) - datetime.timedelta(days=since_days)
    events = []
    with path.open() as handle:
        for lineno, line in enumerate(handle, 1):
            if not line.strip():
                continue
            try:
                event = validate_event(json.loads(line))
            except (TasteError, ValueError) as err:
                print(f"onix-taste: skipping {path}:{lineno}: {err}", file=sys.stderr)
                continue
            if project and event["project"] != project:
                continue
            if cutoff and parse_ts(event["ts"]) < cutoff:
                continue
            events.append(event)
    events.sort(key=lambda e: (parse_ts(e["ts"]), e["card_id"]))
    return events


def normalize_note(note):
    return re.sub(r"\s+", " ", note.strip().lower()).rstrip(".!;,")


def dumps(value):
    return json.dumps(value, indent=2, sort_keys=True, ensure_ascii=False)


# --- record -----------------------------------------------------------------

def cmd_record(args):
    ts = args.ts or mneme_bridge.rfc3339(mneme_bridge.utc_now())
    # Without an explicit card, each event is its own card.
    card_id = args.card_id or f"taste-{uuid.uuid4().hex[:12]}"
    event = validate_event({
        "schema_version": SCHEMA_VERSION, "ts": ts, "action": args.action,
        "card_id": card_id, "project": args.project, "kind": args.kind,
        "note": args.note, "diff_summary": args.diff_summary,
    })
    path = journal_path()
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    line = json.dumps(event, separators=(",", ":"), ensure_ascii=False) + "\n"
    fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
    with os.fdopen(fd, "a", encoding="utf-8") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        handle.write(line)
        handle.flush()
    print(dumps(event) if args.json else f"recorded {event['action']} {card_id} ({event['project']}/{event['kind']})")
    return 0


# --- summary ----------------------------------------------------------------

def summarize(events, project=None, since_days=None, min_recurring=2):
    by_project = collections.defaultdict(list)
    for event in events:
        by_project[event["project"]].append(event)
    projects = []
    for name in sorted(by_project):
        project_events = by_project[name]
        counts = collections.Counter(e["action"] for e in project_events)
        kinds = []
        notes_by_action = {action: collections.Counter() for action in ACTIONS}
        for kind in sorted({e["kind"] for e in project_events}):
            kind_events = [e for e in project_events if e["kind"] == kind]
            notes = {action: collections.Counter() for action in ACTIONS}
            for event in kind_events:
                note = normalize_note(event["note"])
                if note:
                    notes[event["action"]][note] += 1
                    notes_by_action[event["action"]][(kind, note)] += 1
            kind_counts = collections.Counter(e["action"] for e in kind_events)
            kinds.append({
                "kind": kind,
                **{action: kind_counts.get(action, 0) for action in ACTIONS},
                "notes": {action: [{"note": n, "count": c} for n, c in
                                   sorted(notes[action].items(), key=lambda i: (-i[1], i[0]))]
                          for action in ACTIONS},
            })

        def recurring(action):
            return [{"kind": k, "note": n, "count": c}
                    for (k, n), c in sorted(notes_by_action[action].items(), key=lambda i: (-i[1], i[0]))
                    if c >= min_recurring]
        projects.append({
            "project": name,
            "counts": {action: counts.get(action, 0) for action in ACTIONS},
            "kinds": kinds,
            "recurring_rejections": recurring("reject"),
            "recurring_overrides": recurring("override"),
            "accepted_conventions": recurring("approve"),
        })
    return {
        "schema_version": SCHEMA_VERSION,
        "filters": {"project": project, "since_days": since_days},
        "events": len(events),
        "latest_ts": events[-1]["ts"] if events else None,
        "projects": projects,
    }


def cmd_summary(args):
    summary = summarize(read_events(args.project, args.since_days), args.project, args.since_days)
    if args.json:
        print(dumps(summary))
        return 0
    if not summary["projects"]:
        print(f"no taste events in {journal_path()}")
    for project in summary["projects"]:
        counts = project["counts"]
        print(f"{project['project']}: {counts['approve']} approved, {counts['reject']} rejected, "
              f"{counts['override']} overridden")
        for label, key in (("recurring rejection", "recurring_rejections"),
                           ("recurring override", "recurring_overrides"),
                           ("accepted convention", "accepted_conventions")):
            for item in project[key]:
                print(f"  {label} [{item['kind']}] x{item['count']}: {item['note']}")
    return 0


# --- distill ----------------------------------------------------------------

def derive_rules(summary, min_support):
    rules = []
    for project in summary["projects"]:
        for kind in project["kinds"]:
            negative = sum(kind[a] for a in NEGATIVE)
            positive = kind["approve"]
            total = negative + positive
            if negative >= min_support and negative > positive:
                polarity = "avoid"
                merged = collections.Counter()
                for action in NEGATIVE:
                    for item in kind["notes"][action]:
                        merged[item["note"]] += item["count"]
                notes = [{"note": n, "count": c}
                         for n, c in sorted(merged.items(), key=lambda i: (-i[1], i[0]))]
                support = negative
            elif positive >= min_support and positive > negative:
                polarity, notes, support = "prefer", kind["notes"]["approve"], positive
            else:
                continue
            headline = notes[0]["note"] if notes else f"{kind['kind']} changes"
            rule_id = hashlib.sha256(
                f"{project['project']}\0{kind['kind']}\0{polarity}\0{headline}".encode()).hexdigest()[:16]
            rules.append({
                "id": rule_id,
                "project": project["project"],
                "kind": kind["kind"],
                "polarity": polarity,
                "statement": f"{'Avoid' if polarity == 'avoid' else 'Prefer'}: {headline}",
                "support": support,
                "total": total,
                "confidence": round(support / total, 2),
                "evidence": notes[:3],
            })
    return rules


def render_document(project, rules, summary):
    lines = [f"= Engineering taste: {project}", ":onix-taste-schema: 1", "",
             f"Distilled by onix-taste from {summary['events']} taste events "
             f"(latest {summary['latest_ts']}).", "", "== Rules", ""]
    for rule in rules:
        lines.append(f"* *{rule['polarity']}* `{rule['kind']}` ({rule['support']} of {rule['total']}, "
                     f"confidence {rule['confidence']}): {rule['statement']}")
        lines += [f"** evidence x{n['count']}: {n['note']}" for n in rule["evidence"]]
    return "\n".join(lines) + "\n"


def load_state():
    path = distill_state_path()
    if path.exists():
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            data.setdefault("watermark", None)
            data.setdefault("rules", {})
            data.setdefault("documents", {})
            return data
    return {"watermark": None, "rules": {}, "documents": {}}


def save_state(state):
    mneme_bridge.write_text_atomic(distill_state_path(), dumps(state) + "\n", mode=0o600)


def load_pending():
    path = pending_proposals_path()
    if not path.exists():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def save_pending(payload):
    mneme_bridge.write_text_atomic(pending_proposals_path(), dumps(payload) + "\n", mode=0o600)


def clear_pending():
    path = pending_proposals_path()
    try:
        path.unlink()
    except FileNotFoundError:
        pass


def _undelivered_pending_rules(pending, state):
    if not pending:
        return []
    committed = state.get("rules") or {}
    new_ids = set(pending.get("new_rules") or [])
    return [r for r in (pending.get("rules") or [])
            if isinstance(r, dict) and r.get("id") in new_ids and r.get("id") not in committed]


def distill_plan(summary, min_support=2, dry_run=False, if_new=False):
    state = load_state()
    pending = load_pending()
    carried = _undelivered_pending_rules(pending, state)
    watermark = {"events": summary["events"], "latest_ts": summary["latest_ts"],
                 "project": (summary.get("filters") or {}).get("project")}
    if if_new and not carried and (summary["events"] == 0 or state.get("watermark") == watermark):
        return {
            "schema_version": SCHEMA_VERSION,
            "status": "skipped",
            "skipped": True,
            "has_new_rules": False,
            "pending_proposals": 0,
            "reason": "no new taste events since the last watermark",
            "watermark": watermark,
        }
    if not dry_run:
        missing = mneme_bridge.availability()
        if missing:
            return {
                "schema_version": SCHEMA_VERSION,
                "status": "skipped",
                "skipped": True,
                "has_new_rules": False,
                "pending_proposals": len(carried),
                "reason": "mneme_unavailable",
                "detail": missing,
                "watermark": watermark,
            }
    rules = derive_rules(summary, min_support)
    if not dry_run and carried:
        seen_ids = {r["id"] for r in rules}
        for rule in carried:
            if rule["id"] not in seen_ids:
                rules.append(rule)
                seen_ids.add(rule["id"])
    committed_rules = state.get("rules") or {}
    new_rules = sorted(r["id"] for r in rules if r["id"] not in committed_rules)
    by_project = collections.defaultdict(list)
    for rule in rules:
        by_project[rule["project"]].append(rule)
    documents = []
    for project, project_rules in sorted(by_project.items()):
        scope = mneme_bridge.project_scope(project)
        documents.append({
            "project": project,
            "scope": scope,
            "path": f"taste/{scope.split(':', 1)[1]}.adoc",
            "content": render_document(project, project_rules, summary),
        })
    result = {
        "schema_version": SCHEMA_VERSION,
        "status": "ok",
        "dry_run": dry_run,
        "skipped": False,
        "watermark": watermark,
        "min_support": min_support,
        "rules": rules,
        "new_rules": new_rules,
        "has_new_rules": bool(new_rules),
        "pending_proposals": len(new_rules),
        "documents": [{k: v for k, v in d.items() if k != "content" or dry_run} for d in documents],
    }
    if not dry_run:
        for doc in documents:
            receipt = mneme_bridge.import_document(
                doc["scope"], doc["path"], doc["content"], f"Engineering taste: {doc['project']}",
                state.get("documents", {}).get(doc["project"]))
            state.setdefault("documents", {})[doc["project"]] = receipt["documentId"]
            doc_entry = next(d for d in result["documents"] if d["project"] == doc["project"])
            doc_entry["mneme"] = {
                "document_id": receipt["documentId"],
                "workspace_revision": receipt["workspaceRevision"],
            }
            if receipt.get("artifact_path"):
                doc_entry["artifact_path"] = receipt["artifact_path"]
        if new_rules:
            # Persist document IDs without advancing watermark or emitted rules;
            # watermark advances only after `onix-taste card` atomically writes cards.
            save_state(state)
            save_pending({
                "schema_version": SCHEMA_VERSION,
                "dry_run": False,
                "watermark": watermark,
                "rules": rules,
                "new_rules": new_rules,
                "documents": result["documents"],
            })
        else:
            state["watermark"] = watermark
            save_state(state)
            clear_pending()
    return result


def cmd_distill(args):
    if args.summary:
        text = sys.stdin.read() if args.summary == "-" else Path(args.summary).read_text(encoding="utf-8")
        summary = json.loads(text)
        if summary.get("schema_version") != SCHEMA_VERSION:
            raise TasteError("summary schema_version mismatch")
    else:
        summary = summarize(read_events(args.project), args.project)
    result = distill_plan(summary, min_support=args.min_support, dry_run=args.dry_run, if_new=args.if_new)
    print(dumps(result))
    return 0


# --- card -------------------------------------------------------------------

def _resolve_diff_path(doc, card_id):
    if not isinstance(doc, dict):
        return ""
    artifact = doc.get("artifact_path")
    if isinstance(artifact, str) and artifact:
        path = Path(artifact)
        if path.is_file() and not path.is_symlink():
            return str(path)
    content = doc.get("content")
    if isinstance(content, str) and content:
        target = artifacts_dir() / f"{card_id}.adoc"
        mneme_bridge.write_text_atomic(target, content, mode=0o600)
        return str(target)
    return ""


def _build_v1_card(project, project_rules, doc, created_at):
    slug = project_slug(project)
    digest = hashlib.sha256("\0".join(sorted(r["id"] for r in project_rules)).encode()).hexdigest()[:12]
    card_id = f"taste-{slug}-{digest}"
    summary_lines = []
    for rule in project_rules:
        line = f"{rule['statement']} ({rule['kind']}: {rule['support']}/{rule['total']}, conf {rule['confidence']})"
        evidence = rule.get("evidence") or []
        if evidence:
            ev = "; ".join(f"{item['note']} (x{item['count']})" for item in evidence[:3])
            line = f"{line} — evidence: {ev}"
        summary_lines.append(line)
    rule_word = "rule" if len(project_rules) == 1 else "rules"
    return {
        "schema_version": SCHEMA_VERSION,
        "id": card_id,
        "kind": "taste-rule",
        "title": f"Taste rules proposed for {project} ({len(project_rules)} {rule_word})",
        "summary": summary_lines,
        "severity": "info",
        "project": project,
        "created_at": created_at,
        "proof_status": "none",
        "diff_path": _resolve_diff_path(doc, card_id),
        "worktree_path": "",
        "actions": {
            "jump_target": "",
        },
    }


def emit_cards(distilled, commit_watermark=None):
    if not isinstance(distilled, dict):
        raise TasteError("distill payload must be a JSON object")
    if distilled.get("skipped"):
        return {
            "schema_version": SCHEMA_VERSION,
            "emitted": False,
            "count": 0,
            "cards": [],
            "paths": [],
            "reason": distilled.get("reason") or "skipped",
            "watermark_committed": False,
        }
    new_ids = set(distilled.get("new_rules") or [])
    proposed = [r for r in (distilled.get("rules") or []) if isinstance(r, dict) and r.get("id") in new_ids]
    if not proposed:
        return {
            "schema_version": SCHEMA_VERSION,
            "emitted": False,
            "count": 0,
            "cards": [],
            "paths": [],
            "reason": "no new rules",
            "watermark_committed": False,
        }
    docs_by_project = {
        d["project"]: d for d in (distilled.get("documents") or [])
        if isinstance(d, dict) and d.get("project")
    }
    by_project = collections.defaultdict(list)
    for rule in proposed:
        by_project[rule["project"]].append(rule)
    created_at = mneme_bridge.rfc3339(mneme_bridge.utc_now())
    cards_root = mneme_bridge.deck_cards_dir()
    emitted_cards = []
    emitted_paths = []
    for project, project_rules in sorted(by_project.items()):
        card = _build_v1_card(project, project_rules, docs_by_project.get(project), created_at)
        dest = cards_root / f"{card['id']}.json"
        mneme_bridge.write_text_atomic(dest, dumps(card) + "\n", mode=0o600)
        emitted_cards.append(card)
        emitted_paths.append(str(dest))

    should_commit = (not bool(distilled.get("dry_run"))) if commit_watermark is None else bool(commit_watermark)
    watermark_committed = False
    if should_commit:
        state = load_state()
        rules_registry = state.setdefault("rules", {})
        for rule in proposed:
            rules_registry[rule["id"]] = {
                "project": rule["project"],
                "statement": rule["statement"],
            }
        if distilled.get("watermark") is not None:
            state["watermark"] = distilled["watermark"]
        save_state(state)
        clear_pending()
        watermark_committed = True

    return {
        "schema_version": SCHEMA_VERSION,
        "emitted": True,
        "count": len(emitted_cards),
        "cards": emitted_cards,
        "paths": emitted_paths,
        "watermark_committed": watermark_committed,
    }


def cmd_card(args):
    distilled = None
    if args.from_pending:
        distilled = load_pending()
    else:
        raw = "" if sys.stdin.isatty() else sys.stdin.read()
        if raw.strip():
            distilled = json.loads(raw)
        else:
            distilled = load_pending()
    if distilled is None:
        print(dumps({
            "schema_version": SCHEMA_VERSION,
            "emitted": False,
            "count": 0,
            "cards": [],
            "paths": [],
            "reason": "no pending proposals",
            "watermark_committed": False,
        }))
        return 0
    if args.commit_watermark:
        commit = True
    elif args.no_commit_watermark:
        commit = False
    else:
        commit = None
    print(dumps(emit_cards(distilled, commit_watermark=commit)))
    return 0


# --- sync -------------------------------------------------------------------

def cmd_sync(args):
    summary = summarize(read_events(args.project), args.project)
    distilled = distill_plan(summary, min_support=args.min_support, dry_run=args.dry_run, if_new=args.if_new)
    if distilled.get("skipped"):
        print(dumps(distilled))
        return 0
    if args.dry_run:
        print(dumps({
            "schema_version": SCHEMA_VERSION,
            "status": "ok",
            "dry_run": True,
            "skipped": False,
            "distill": distilled,
            "card": {
                "schema_version": SCHEMA_VERSION,
                "emitted": False,
                "count": 0,
                "cards": [],
                "paths": [],
                "reason": "dry-run",
                "watermark_committed": False,
            },
        }))
        return 0
    if distilled.get("has_new_rules") or distilled.get("pending_proposals", 0) > 0:
        card_out = emit_cards(distilled, commit_watermark=True)
    else:
        card_out = {
            "schema_version": SCHEMA_VERSION,
            "emitted": False,
            "count": 0,
            "cards": [],
            "paths": [],
            "reason": "no new rules",
            "watermark_committed": False,
        }
    print(dumps({
        "schema_version": SCHEMA_VERSION,
        "status": "ok",
        "dry_run": False,
        "skipped": False,
        "distill": distilled,
        "card": card_out,
    }))
    return 0


# --- recall -----------------------------------------------------------------

def tokens(text):
    return {w for w in WORD_RE.findall(text.lower()) if w not in STOPWORDS}


def default_project():
    try:
        top = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True,
                             text=True, timeout=1, check=False).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        top = ""
    return Path(top).name if top else None


def cmd_recall(args):
    question = " ".join(args.question)
    wanted = tokens(question)
    project = args.project or default_project()
    scored = []
    for event in read_events(args.project):
        haystack = tokens(" ".join(event[f] for f in ("project", "kind", "note", "diff_summary")))
        score = len(wanted & haystack)
        if score:
            scored.append((score, event["ts"], event))
    scored.sort(key=lambda item: (-item[0], item[1]))
    journal_hits = [event for _, _, event in scored[:args.limit]]
    scopes = [mneme_bridge.project_scope(project)] if project else []
    if not args.project:
        scopes += [mneme_bridge.project_scope(p) for p in sorted({e["project"] for e in journal_hits})]
    recalls = [mneme_bridge.recall(scope, question, max_items=args.limit)
               for scope in dict.fromkeys(scopes)]
    if args.json:
        print(dumps({"question": question, "project": project, "mneme": recalls, "journal": journal_hits}))
        return 0
    for recall in recalls:
        print(f"mneme {recall['scope']}: {recall['status']} {recall.get('reason', '')}".rstrip())
        for hit in recall["hits"]:
            print(f"  - {hit['text'][:300]}")
    print(f"taste journal: {len(journal_hits)} matching events")
    for event in journal_hits:
        print(f"  {event['ts']} {event['action']} {event['project']}/{event['kind']}: {event['note']}")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(prog="onix-taste", description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)

    record = sub.add_parser("record", help="append one taste event to the journal")
    record.add_argument("--action", required=True, choices=ACTIONS)
    record.add_argument("--project", required=True)
    record.add_argument("--kind", required=True)
    record.add_argument("--note", required=True)
    record.add_argument("--card-id")
    record.add_argument("--diff-summary", default="")
    record.add_argument("--ts", help="RFC 3339 timestamp (default: now)")
    record.add_argument("--json", action="store_true")
    record.set_defaults(func=cmd_record)

    summary = sub.add_parser("summary", help="aggregate rejections, overrides, conventions")
    summary.add_argument("--project")
    summary.add_argument("--since-days", type=int)
    summary.add_argument("--json", action="store_true")
    summary.set_defaults(func=cmd_summary)

    distill = sub.add_parser("distill", help="distill repeated signals into rules recorded in mneme")
    distill.add_argument("--project")
    distill.add_argument("--summary", help="summary JSON file or - for stdin (default: compute)")
    distill.add_argument("--min-support", type=int, default=2)
    distill.add_argument("--dry-run", action="store_true", help="print deterministic JSON; no writes")
    distill.add_argument("--if-new", action="store_true", help="skip when no events since the watermark")
    distill.set_defaults(func=cmd_distill)

    card = sub.add_parser("card", help="emit v1 decision cards to onix-deck/cards/ and commit watermark")
    card.add_argument("--from-pending", action="store_true",
                      help="read undelivered proposals from pending-proposals.json")
    commit_group = card.add_mutually_exclusive_group()
    commit_group.add_argument("--commit-watermark", action="store_true",
                              help="commit watermark and emitted rules after atomic card writes")
    commit_group.add_argument("--no-commit-watermark", action="store_true",
                              help="do not commit watermark after emitting cards")
    card.set_defaults(func=cmd_card)

    sync = sub.add_parser("sync", help="run summary, distill, and atomic card emission end-to-end")
    sync.add_argument("--project")
    sync.add_argument("--min-support", type=int, default=2)
    sync.add_argument("--dry-run", action="store_true", help="print deterministic plan; no writes")
    sync.add_argument("--if-new", action="store_true", help="skip when no events since the watermark")
    sync.set_defaults(func=cmd_sync)

    recall = sub.add_parser("recall", help="causal recall from mneme and the taste journal")
    recall.add_argument("question", nargs="+")
    recall.add_argument("--project")
    recall.add_argument("--limit", type=int, default=5)
    recall.add_argument("--json", action="store_true")
    recall.set_defaults(func=cmd_recall)

    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except (TasteError, RuntimeError, OSError, ValueError) as err:
        print(f"onix-taste: {err}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
