## ADDED Requirements

### Requirement: Sketch capture

r[onix.aspen3.sketch_swarm.capture] `aspen3` MUST provide `sketch-capture`, which captures a screen region, an image, PDF, Xournal++ or Rnote file, the newest sketch export, or the clipboard image, stores it as a PNG of at most 2048 pixels per side at `~/.local/state/onix-sketch/sessions/<id>/sketch.png`, and prints a one-line JSON capture manifest. With `--voice` it MUST record a bounded voice note and add its Earwig transcript to the intent.

#### Scenario: File capture produces a manifest

- GIVEN a PNG file
- WHEN `sketch-capture --file <png> --note <text>` runs
- THEN the session directory contains `sketch.png` and `capture.json`
- AND stdout is the same manifest with the note as its intent

#### Scenario: Voice note ends early on request

- GIVEN `sketch-capture --voice` is recording
- WHEN `sketch-capture --stop-voice` runs
- THEN the recording stops and the transcript becomes part of the intent

### Requirement: Sketch compilation

r[onix.aspen3.sketch_swarm.compile] `sketch-compile compile` MUST confine all staged outputs to `~/.local/state/onix-sketch/sessions/<id>` (strictly validating `<id>` as a single path component and rejecting arbitrary directories or symlinks), bound image size before reading into memory, restrict vision requests to loopback origins unless `--allow-remote` or `ONIX_VISION_ALLOW_REMOTE=1` is set (redacting HTTP error bodies), coerce the returned plan to its schema, compute a deterministic `artifact_sha256` over the project, base revision, diff and staged files, and write `metadata.json`, `proposal.md`, `design.md`, `tasks.md` and `specs/<capability>/spec.md` plus `change.diff`. When the plan lists two or more pipeline stages it MUST also write an inert, fail-closed `workflow.ncl` Lattice DAG (never executing raw model-supplied shell commands) that passes `lattice import --check`.

#### Scenario: Model reply becomes a Cairn change

- GIVEN the endpoint answers with a JSON plan, possibly fenced or after a think block
- WHEN `sketch-compile compile` runs
- THEN the staging directory holds the five Cairn files
- AND `change.diff` creates them under `.cairn/changes/<change_name>/`

#### Scenario: Unreachable endpoint fails the run

- GIVEN the endpoint refuses the connection
- WHEN `sketch-compile compile` runs without `--dry-run`
- THEN it exits non-zero with the endpoint error and writes no card

### Requirement: Offline compilation

r[onix.aspen3.sketch_swarm.offline] `sketch-compile compile --dry-run` (or `ONIX_SKETCH_DRY_RUN=1`) MUST NOT open a network connection and MUST derive the same artifacts deterministically from the intent text and image metadata.

#### Scenario: Dry run needs no network

- GIVEN no vision endpoint is reachable
- WHEN `sketch-compile compile --dry-run` runs on a 1×1 PNG with an intent of three arrow-separated stages
- THEN it writes the Cairn change, `change.diff` and a three-node `workflow.ncl`

### Requirement: Decision Card

r[onix.aspen3.sketch_swarm.card] `sketch-compile card` MUST strictly validate the session ID and staged digest, and write `~/.local/state/onix-deck/cards/sketch-<id>.json` atomically (`0600`) with `schema_version` 1, `kind` `sketch-cairn`, `severity` `info`, `proof_status` `pending`, the target `project`, an RFC 3339 `created_at`, `diff_path`, `worktree_path`, and `actions.approve_cmd` as an argv list pinning `--session`, `--expected-project`, and `--expected-sha256`.

#### Scenario: Card follows the deck schema

- GIVEN a compile result
- WHEN `sketch-compile card --result -` runs
- THEN the card file holds every field of the shared Decision Card schema
- AND `actions.approve_cmd` is `sketch-compile promote --session <id> --expected-project <project> --expected-sha256 <sha256>`

### Requirement: Promotion

r[onix.aspen3.sketch_swarm.promote] `sketch-compile promote --session <id> --expected-project <project> --expected-sha256 <sha256>` MUST derive the staging directory strictly beneath `~/.local/state/onix-sketch/sessions/<id>`, re-compute the bundle digest and fail closed on any project or artifact drift, verify canonical checkout origin and returned worktree ownership, create a worktree with `onix-worktree-gc new`, apply `change.diff` on a new `sketch/<id>` branch, and commit it there (rolling back only that attempt on failure), without pushing or modifying the canonical checkout. It MUST refuse to promote the same session twice.

#### Scenario: Approved change lands on a branch

- GIVEN a compiled session for `org/repo` with a canonical checkout under `~/git`
- WHEN its card's `approve_cmd` runs
- THEN a new worktree on branch `sketch/<id>` has one commit adding the change files
- AND `promoted.json` records the worktree path and commit

### Requirement: Tablet launcher

r[onix.aspen3.sketch_swarm.launcher] `aspen3` MUST install `onix-sketch-swarm`, `sketch-capture`, `sketch-compile`, `grim`, `slurp`, `wl-clipboard` and `libnotify`, and a `Sketch to Swarm` desktop entry that starts a region capture with a voice note and offers actions for the newest Rnote sketch, the clipboard image, a silent region and stopping the voice note.

#### Scenario: Launcher entry exists

- GIVEN the aspen3 Home Manager configuration is evaluated
- WHEN its desktop entries are rendered
- THEN `onix-sketch-swarm.desktop` runs `onix-sketch-swarm --region --voice`

### Requirement: Lattice workflow

r[onix.aspen3.sketch_swarm.workflow] The repository MUST provide `workflows/multimodal/sketch-to-cairn.ncl`, a typed Lattice DAG chaining `sketch-capture`, `sketch-compile compile --capture -` and `sketch-compile card --result -` stdout to stdin, and `aspen3` MUST install it as `/etc/onix/workflows/multimodal/sketch-to-cairn.ncl`.

#### Scenario: Workflow validates

- GIVEN the workflow file
- WHEN `lattice import --check` runs on it
- THEN it reports a valid three-node, two-edge workflow
