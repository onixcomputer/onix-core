"""onix-taste: record, summarize, distill, and recall engineering taste signals.

Journal: $XDG_STATE_HOME/onix-mneme/taste-events.jsonl, one schema_version 1
event per line. Distilled rules are imported into mneme as one AsciiDoc
document per project (scope project:<name>).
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
STOPWORDS = frozenset("the and for why did was were with that this from into what when how are not "
                      "have has had our you can should would its it's".split())


class TasteError(ValueError):
    pass


def journal_path():
    return mneme_bridge.state_dir() / "taste-events.jsonl"


def distill_state_path():
    return mneme_bridge.state_dir() / "distilled.json"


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
    with path.open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        handle.write(line)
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
        return json.loads(path.read_text())
    return {"watermark": None, "rules": {}, "documents": {}}


def cmd_distill(args):
    state = load_state()
    if args.summary:
        text = sys.stdin.read() if args.summary == "-" else Path(args.summary).read_text()
        summary = json.loads(text)
        if summary.get("schema_version") != SCHEMA_VERSION:
            raise TasteError("summary schema_version mismatch")
    else:
        summary = summarize(read_events(args.project), args.project)
    watermark = {"events": summary["events"], "latest_ts": summary["latest_ts"],
                 "project": (summary.get("filters") or {}).get("project")}
    if args.if_new and (summary["events"] == 0 or state.get("watermark") == watermark):
        print(dumps({"schema_version": SCHEMA_VERSION, "skipped": True, "has_new_rules": False,
                     "reason": "no new taste events since the last watermark", "watermark": watermark}))
        return 0
    rules = derive_rules(summary, args.min_support)
    new_rules = sorted(r["id"] for r in rules if r["id"] not in state.get("rules", {}))
    by_project = collections.defaultdict(list)
    for rule in rules:
        by_project[rule["project"]].append(rule)
    documents = []
    for project, project_rules in sorted(by_project.items()):
        documents.append({
            "project": project,
            "scope": mneme_bridge.project_scope(project),
            "path": f"taste/{mneme_bridge.project_scope(project).split(':', 1)[1]}.adoc",
            "content": render_document(project, project_rules, summary),
        })
    result = {
        "schema_version": SCHEMA_VERSION,
        "dry_run": args.dry_run,
        "skipped": False,
        "watermark": watermark,
        "min_support": args.min_support,
        "rules": rules,
        "new_rules": new_rules,
        "has_new_rules": bool(new_rules),
        "documents": [{k: v for k, v in d.items() if k != "content" or args.dry_run} for d in documents],
    }
    if not args.dry_run:
        for doc in documents:
            receipt = mneme_bridge.import_document(
                doc["scope"], doc["path"], doc["content"], f"Engineering taste: {doc['project']}",
                state.get("documents", {}).get(doc["project"]))
            state.setdefault("documents", {})[doc["project"]] = receipt["documentId"]
            next(d for d in result["documents"] if d["project"] == doc["project"])["mneme"] = {
                "document_id": receipt["documentId"], "workspace_revision": receipt["workspaceRevision"]}
        state["rules"] = {r["id"]: {"project": r["project"], "statement": r["statement"]} for r in rules}
        state["watermark"] = watermark
        path = distill_state_path()
        path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(dumps(state) + "\n")
        tmp.replace(path)
    print(dumps(result))
    return 0


# --- card -------------------------------------------------------------------

def cmd_card(args):
    distilled = json.loads(sys.stdin.read())
    new_ids = set(distilled.get("new_rules") or [])
    proposed = [r for r in distilled.get("rules") or [] if r["id"] in new_ids]
    if not proposed:
        print(dumps({"schema_version": SCHEMA_VERSION, "emitted": False, "reason": "no new rules"}))
        return 0
    card_id = "taste-rules-" + hashlib.sha256("\0".join(sorted(new_ids)).encode()).hexdigest()[:12]
    card = {
        "schema_version": SCHEMA_VERSION,
        "card_id": card_id,
        "kind": "repo-rule-proposal",
        "source_watermark": distilled.get("watermark"),
        "rules": proposed,
        "respond_with": f"onix-taste record --card-id {card_id} --action approve|reject|override "
                        "--project <project> --kind repo-rule --note '<why>'",
    }
    cards = mneme_bridge.state_dir() / "decision-cards"
    cards.mkdir(parents=True, exist_ok=True, mode=0o700)
    (cards / f"{card_id}.json").write_text(dumps(card) + "\n")
    print(dumps({**card, "emitted": True, "path": str(cards / f"{card_id}.json")}))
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

    card = sub.add_parser("card", help="emit a decision card for new rules in distill JSON on stdin")
    card.set_defaults(func=cmd_card)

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
