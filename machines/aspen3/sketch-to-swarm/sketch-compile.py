"""sketch-compile: turn a captured pen sketch into a staged Cairn change.

Subcommands (each reads the previous stage's JSON on stdin with ``-``):

  compile  sketch + intent -> Cairn change scaffold, optional Lattice DAG,
           and a reviewable change.diff; prints the compile result JSON
  card     compile result -> Decision Card in ~/.local/state/onix-deck/cards
  run      compile + card in one process
  promote  apply a staged change.diff to a fresh worktree of the target
           repository and commit it there (the Decision Card approve_cmd)

The vision model is any OpenAI-compatible chat completions endpoint
($ONIX_VISION_URL, default http://127.0.0.1:8080/v1/chat/completions).
--dry-run (or ONIX_SKETCH_DRY_RUN=1) never touches the network and derives
the plan from a deterministic template over the intent text and the image.

Python 3 standard library only.
"""

import argparse
import base64
import datetime
import hashlib
import json
import os
import re
import secrets
import shutil
import shlex
import struct
import subprocess
import sys
import tempfile
import unicodedata
import urllib.error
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
  "pipeline": [{"label": "stage name", "command": "shell command or empty"}]
}
"pipeline" lists the stages, in order, only when the sketch describes a
multi-stage pipeline or workflow; otherwise use []. Never invent file
contents you cannot see; say what is uncertain in "risks".
"""


class SketchError(Exception):
    """A user-facing failure; printed without a traceback."""


# --------------------------------------------------------------------------
# Small helpers


def now_rfc3339():
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    return now.isoformat().replace("+00:00", "Z")


def new_sketch_id():
    stamp = datetime.datetime.now(datetime.timezone.utc)
    return stamp.strftime("%Y%m%dT%H%M%SZ") + "-" + secrets.token_hex(2)


def state_root():
    explicit = os.environ.get("ONIX_SKETCH_STATE")
    if explicit:
        return Path(explicit)
    xdg = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(xdg) / "onix-sketch"


def cards_root():
    explicit = os.environ.get("ONIX_DECK_CARDS")
    if explicit:
        return Path(explicit)
    xdg = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(xdg) / "onix-deck" / "cards"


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
        raw = sys.stdin.read() if arg == "-" else Path(arg).read_text()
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


def write_atomic(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as handle:
            handle.write(text)
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


def emit(value):
    sys.stdout.write(json.dumps(value, separators=(",", ":")) + "\n")
    sys.stdout.flush()


# --------------------------------------------------------------------------
# Image and project handling


def png_metadata(path):
    try:
        data = path.read_bytes()
    except OSError as error:
        raise SketchError(f"cannot read image {path}: {error}") from error
    if len(data) > MAX_IMAGE_BYTES:
        raise SketchError(f"{path}: {len(data)} bytes exceeds the 20 MiB cap")
    if not data.startswith(PNG_SIGNATURE) or data[12:16] != b"IHDR":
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


def resolve_project(name):
    """Return ``org/repo`` for a project name, resolving bare repo names
    against the canonical checkouts under ~/git."""
    name = name.strip().strip("/")
    if not name:
        raise SketchError("empty --project")
    if "/" in name:
        org, _, repo = name.partition("/")
        if not org or not repo or "/" in repo:
            raise SketchError(f"--project {name!r}: expected org/repo")
        return name
    root = git_root()
    direct = root / name
    if (direct / ".git").exists():
        slug = git_remote_slug(direct)
        if slug:
            return slug
    if root.is_dir():
        for org_dir in sorted(root.iterdir()):
            if (org_dir / name / ".git").exists():
                return f"{org_dir.name}/{name}"
    raise SketchError(
        f"--project {name!r}: no checkout under {root}; pass org/repo"
    )


def git_root():
    return Path(os.environ.get("ONIX_SKETCH_GIT_ROOT") or Path.home() / "git")


def find_checkout(project):
    """The canonical checkout of ``org/repo``: ~/git/<org>/<repo>, or
    ~/git/<repo> when its origin is that repository."""
    org, _, repo = project.partition("/")
    root = git_root()
    nested, direct = root / org / repo, root / repo
    if (nested / ".git").exists():
        return nested
    slug = git_remote_slug(direct) if (direct / ".git").exists() else None
    if slug and slug.lower() == project.lower():
        return direct
    raise SketchError(f"no canonical checkout of {project} under {root}")


def planned_worktree(project, sketch_id):
    root = os.environ.get("ONIX_WORKTREE_ROOT") or str(
        Path.home() / ".local/state/worktrees"
    )
    return str(Path(root).expanduser() / project / f"sketch-{sketch_id}")


# --------------------------------------------------------------------------
# Vision model


def vision_request(image_bytes, intent, project, args):
    url = args.url or os.environ.get("ONIX_VISION_URL") or DEFAULT_URL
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
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = json.loads(response.read().decode())
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")[:400]
        raise SketchError(f"vision endpoint {url}: HTTP {error.code}: {detail}")
    except (urllib.error.URLError, OSError, ValueError) as error:
        raise SketchError(f"vision endpoint {url}: {error}") from error
    try:
        content = payload["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError) as error:
        raise SketchError(f"vision endpoint {url}: no message content") from error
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
        "pipeline": [{"label": stage, "command": ""} for stage in stages],
    }


def normalize_plan(raw, sketch_id):
    """Coerce a model or template plan into the complete schema."""
    fallback_slug = f"sketch-{sketch_id.lower()}"
    fallback_slug = re.sub(r"[^a-z0-9-]", "-", fallback_slug)
    title = shorten(clean_text(raw.get("title"), f"Sketch {sketch_id}"), 72)
    change_name = slugify(
        clean_text(raw.get("change_name")) or title, fallback_slug
    )
    capability = slugify(clean_text(raw.get("capability")) or change_name,
                         change_name)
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

    pipeline = []
    for entry in raw.get("pipeline") or []:
        if isinstance(entry, dict):
            label = clean_text(entry.get("label"))
            command = entry.get("command")
            command = command.strip() if isinstance(command, str) else ""
        else:
            label, command = clean_text(entry), ""
        if label:
            pipeline.append({"label": label[:64], "command": command})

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
        lines += [f"{n}. {stage['label']}"
                  for n, stage in enumerate(plan["pipeline"], start=1)]
        lines += ["", "`workflow.ncl` is the starter Lattice DAG for them.", ""]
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
    """A shell-node Lattice DAG with one node per sketched stage, chained
    stdout -> stdin. Stages without a command fail closed."""
    nodes, edges, configs = [], [], []
    for index, stage in enumerate(plan["pipeline"]):
        node_id = index + 1
        base = node_id * 10
        nodes.append(
            f"    {{ id = {node_id}, label = {nickel_string(stage['label'])}, "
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
        message = f"stage \"{stage['label']}\" has no command yet"
        command = stage["command"] or (
            f"echo {shlex.quote(message)} >&2; exit 1"
        )
        configs.append(
            f"    shell_config {node_id} {nickel_string(command)} "
            f"{'true' if index else 'false'},"
        )
    return f"""\
# Starter Lattice DAG for "{plan['title']}" (compiled from a sketch).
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
    description = {nickel_string(plan['title'])},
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
# Subcommands


def load_capture(args):
    """Merge the capture manifest (if any) with explicit flags."""
    capture = read_json_arg(args.capture) if args.capture else {}
    sketch_id = capture.get("id") or new_sketch_id()
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", sketch_id):
        raise SketchError(f"invalid sketch id {sketch_id!r}")
    session = Path(capture.get("dir") or state_root() / sketch_id)
    session.mkdir(parents=True, exist_ok=True)

    image = Path(args.image or capture.get("image") or session / "sketch.png")
    target = session / "sketch.png"
    if image.resolve() != target.resolve():
        png_metadata(image)
        shutil.copyfile(image, target)
    intent = (args.intent if args.intent is not None
              else capture.get("intent") or "").strip()
    project = (args.project or os.environ.get("ONIX_SKETCH_PROJECT")
               or capture.get("project") or DEFAULT_PROJECT)
    mneme = capture.get("mneme") if isinstance(capture.get("mneme"), dict) else {}
    return sketch_id, session, target, intent, project, mneme.get("target")


def cmd_compile(args):
    sketch_id, session, image, intent, project, mneme_target = load_capture(args)
    project = resolve_project(project)
    image_bytes, image_meta = png_metadata(image)
    dry_run = args.dry_run or env_flag("ONIX_SKETCH_DRY_RUN")

    if dry_run:
        compiled_by = "offline template"
        raw_plan = template_plan(intent, sketch_id, image_meta)
    else:
        model, raw_plan = vision_request(image_bytes, intent, project, args)
        compiled_by = f"vision model {model}"
    plan = normalize_plan(raw_plan, sketch_id)
    write_atomic(session / "plan.json", json.dumps(plan, indent=2) + "\n")

    source = {
        "id": sketch_id,
        "image": str(image),
        "sha256": image_meta["sha256"],
        "intent": intent,
        "compiled_by": compiled_by,
        "mneme_target": mneme_target,
    }
    change_dir = Path(args.out_dir) if args.out_dir else session / "cairn-change"
    if change_dir.exists():
        shutil.rmtree(change_dir)
    capability = plan["capability"]
    contents = {
        "metadata.json": json.dumps(METADATA) + "\n",
        "proposal.md": render_proposal(plan, source),
        "design.md": render_design(plan, source),
        "tasks.md": render_tasks(plan),
        f"specs/{capability}/spec.md": render_spec(plan),
    }
    for relative, text in contents.items():
        write_atomic(change_dir / relative, text)

    repo_files = {
        f".cairn/changes/{plan['change_name']}/{relative}": text
        for relative, text in contents.items()
    }
    workflow_path = session / "workflow.ncl"
    if plan["pipeline"]:
        workflow = render_workflow(plan, now_rfc3339())
        write_atomic(workflow_path, workflow)
        repo_files[f"workflows/{plan['change_name']}.ncl"] = workflow
    else:
        workflow_path.unlink(missing_ok=True)
    diff_path = session / "change.diff"
    write_atomic(diff_path, new_file_diff(repo_files))

    result = {
        "schema_version": SCHEMA_VERSION,
        "id": sketch_id,
        "dir": str(session),
        "project": project,
        "title": plan["title"],
        "summary": plan["summary"],
        "change_name": plan["change_name"],
        "change_dir": str(change_dir),
        "workflow_path": str(workflow_path) if plan["pipeline"] else None,
        "diff_path": str(diff_path),
        "worktree_path": planned_worktree(project, sketch_id),
        "compiled_by": compiled_by,
        "image": str(image),
        "intent": intent,
        "created_at": now_rfc3339(),
    }
    write_atomic(session / "compile.json", json.dumps(result, indent=2) + "\n")
    return result


def self_command():
    explicit = os.environ.get("ONIX_SKETCH_COMPILE_BIN")
    if explicit:
        return explicit
    return "sketch-compile" if shutil.which("sketch-compile") else (
        os.path.realpath(sys.argv[0])
    )


def build_card(result):
    sketch_id = result["id"]
    summary = list(result["summary"])
    summary.append(
        f"Stages Cairn change `{result['change_name']}` for {result['project']}"
    )
    if result.get("workflow_path"):
        summary.append("Includes a starter Lattice DAG")
    summary.append(f"Compiled by {result['compiled_by']}")
    return {
        "schema_version": SCHEMA_VERSION,
        "id": f"sketch-{sketch_id}",
        "kind": "sketch-cairn",
        "title": result["title"],
        "summary": summary,
        "severity": "info",
        "project": result["project"],
        "created_at": now_rfc3339(),
        "proof_status": "pending",
        "diff_path": result["diff_path"],
        "worktree_path": result["worktree_path"],
        "actions": {
            "approve_cmd": [self_command(), "promote", "--staging",
                            result["dir"]],
            "jump_target": result["dir"],
        },
    }


def cmd_card(result, cards_dir=None):
    required = ("id", "dir", "project", "title", "summary", "change_name",
                "diff_path", "worktree_path", "compiled_by")
    missing = [key for key in required if key not in result]
    if missing:
        raise SketchError(f"compile result lacks {', '.join(missing)}")
    card = build_card(result)
    directory = Path(cards_dir) if cards_dir else cards_root()
    path = directory / f"{card['id']}.json"
    write_atomic(path, json.dumps(card, indent=2) + "\n")
    return {"card_path": str(path), "card": card}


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


def cmd_promote(args):
    session = Path(args.staging)
    result = read_json_arg(str(session / "compile.json"))
    previous = session / "promoted.json"
    if previous.exists():
        done = read_json_arg(str(previous))
        raise SketchError(
            f"already promoted to {done.get('worktree_path')} "
            f"({done.get('commit', '')[:12]})"
        )
    diff_path = Path(result["diff_path"])
    if not diff_path.is_file():
        raise SketchError(f"{diff_path} is missing; recompile the sketch")
    slug = f"sketch-{result['id']}"
    branch = f"sketch/{result['id']}"
    checkout = find_checkout(result["project"])
    created = json.loads(run_checked([
        "onix-worktree-gc", "new", result["project"], slug, "--json",
        "--roots", str(checkout),
    ]))
    worktree = created["worktree_path"]
    run_checked(["git", "-C", worktree, "switch", "-c", branch])
    run_checked(["git", "-C", worktree, "apply", "--index", str(diff_path)])
    message = (
        f"cairn({result['change_name']}): stage sketch change\n\n"
        f"{result['title']}\n\n"
        f"Compiled from sketch {result['id']} by {result['compiled_by']}.\n"
    )
    run_checked(["git", "-C", worktree, "commit", "--quiet", "-m", message])
    commit = run_checked(["git", "-C", worktree, "rev-parse", "HEAD"]).strip()
    promoted = {
        "schema_version": SCHEMA_VERSION,
        "id": result["id"],
        "project": result["project"],
        "worktree_path": worktree,
        "branch": branch,
        "commit": commit,
        "promoted_at": now_rfc3339(),
    }
    write_atomic(session / "promoted.json", json.dumps(promoted, indent=2) + "\n")
    return promoted


def add_compile_flags(parser):
    parser.add_argument("--capture", help="capture manifest JSON (- = stdin)")
    parser.add_argument("--image", help="PNG to compile instead of the "
                        "manifest's sketch.png")
    parser.add_argument("--intent", help="spoken/typed intent text")
    parser.add_argument("--project", help="target repository (org/repo or "
                        f"a repo under ~/git; default {DEFAULT_PROJECT})")
    parser.add_argument("--out-dir", help="Cairn change staging directory")
    parser.add_argument("--dry-run", action="store_true",
                        help="offline deterministic template; no network")
    parser.add_argument("--url", help=f"chat completions URL ({DEFAULT_URL})")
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
    card.add_argument("--cards-dir", help="Decision Card directory")
    run = sub.add_parser("run", help="compile, then write the Decision Card")
    add_compile_flags(run)
    run.add_argument("--cards-dir", help="Decision Card directory")
    promote = sub.add_parser("promote", help="apply a staged change to a "
                             "fresh worktree of the target repository")
    promote.add_argument("--staging", required=True,
                         help="sketch session directory")
    args = parser.parse_args(argv)

    try:
        if args.command == "compile":
            emit(cmd_compile(args))
        elif args.command == "card":
            emit(cmd_card(read_json_arg(args.result), args.cards_dir))
        elif args.command == "run":
            emit(cmd_card(cmd_compile(args), args.cards_dir))
        else:
            emit(cmd_promote(args))
    except SketchError as error:
        print(f"sketch-compile: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
