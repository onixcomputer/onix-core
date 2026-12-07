# Design: Sketch to Swarm on the aspen3 tablet

## Context

aspen3 runs Niri and Noctalia, has a Wacom-class stylus, ships Rnote and Xournal++ in brittonr's profile, and runs the Earwig dictation daemon, whose `earwig transcribe` CLI turns a WAV file into text. Tablet mode (`machines/aspen3/tablet-mode.nix`) already tracks the keyboard cover. The decision deck lane defines the card directory `~/.local/state/onix-deck/cards/*.json` and executes a card's `approve_cmd` as an argv list, never through a shell. Cairn changes in these repositories are `metadata.json`, `proposal.md`, `design.md`, `tasks.md` and `specs/<capability>/spec.md`. Worktrees must come from `onix-worktree-gc new`.

## Decisions

### 1. Three atomic stages joined by one JSON line each

**Choice:** `sketch-capture` prints a capture manifest, `sketch-compile compile --capture -` reads it and prints a compile result, and `sketch-compile card --result -` reads that and prints the card. The Lattice DAG wires the same commands stdout → stdin, and `onix-sketch-swarm` imports and runs `workflows/multimodal/sketch-to-cairn.ncl` via `lattice run --allow-local-effects` when available, with a clean direct-CLI fallback.

**Rationale:** Every stage can be rerun alone from the files it left in the session directory (`capture.json`, `compile.json`), the DAG and the CLI cannot drift apart, and no stage has to parse another's logs. Inputs reach the DAG through `lattice run --env`, which the capture and compile stages read (`ONIX_SKETCH_SOURCE`, `ONIX_SKETCH_VOICE`, `ONIX_SKETCH_NOTE`, `ONIX_SKETCH_PROJECT`, `ONIX_SKETCH_DRY_RUN`).

### 2. Normalize every source to one bounded PNG

**Choice:** Regions come from `slurp` + `grim`; PDFs and Xournal++ files render one page with `pdftoppm` (Xournal++ via `xournalpp --create-pdf`); Rnote files export their pages with `rnote-cli export doc-pages` and default to the last page; raster files and clipboard images pass through. ImageMagick writes `sketch.png` with at most 2048 px per side.

**Rationale:** The vision request then carries one PNG data URI of bounded size, and the compile stage can check the PNG signature and dimensions with the standard library alone.

### 3. A schema-checked plan, rendered locally

**Choice:** The model answers one JSON plan (title, slugs, summary, why, changes, impact, context, decisions, risks, tasks, requirements with scenarios, pipeline stages). `sketch-compile` extracts it from fenced or `<think>`-prefixed replies, coerces every field to the schema (slugs to kebab case, requirement statements to `MUST`, missing scenarios to a generic one) and renders the Markdown itself. `--dry-run` replaces the model with a template over the intent text: arrows (`->`, `→`, `=>`) or `then` split it into pipeline stages.

**Rationale:** The model never writes files or Markdown structure, so a sloppy answer still yields a change that Cairn can parse. The template keeps tests and offline use free of network and model state. A failed request fails the run and keeps the capture instead of silently substituting the template.

### 4. The reviewed bundle digest is what gets promoted

**Choice:** Compile confines every session strictly under `~/.local/state/onix-sketch/sessions/<id>` (rejecting traversal IDs, arbitrary directories, and symlinks), writes `change.diff`, and computes a deterministic `artifact_sha256` over `project`, `base_rev`, `change_name`, `change.diff`, and all staged Cairn/DAG files. The card's `approve_cmd` pins `sketch-compile promote --session <id> --expected-project <project> --expected-sha256 <sha256>`. `promote` re-computes the digest on disk, fails closed on any drift, verifies the canonical checkout's `origin` remote and the returned worktree's path and git ownership, applies `change.diff` on `sketch/<id>`, commits, and rolls back only its own attempt on failure.

**Rationale:** The reviewer inspects the exact immutable digest that lands. The canonical checkout is never modified, nothing is pushed, and mutated staged files cannot slip into promotion.

### 5. Starter Lattice DAGs are inert and fail closed

**Choice:** For a pipeline, the generated `workflow.ncl` uses the plain shell-node schema of the Lattice examples, one node per stage chained stdout → stdin. Every generated stage emits an inert fail-closed stub describing the stage (`printf ... >&2; exit 1`) and never embeds raw model-supplied shell commands. Offline runs reuse `capture.json`'s `created_at` timestamp for deterministic diffs.

**Rationale:** The DAG passes `lattice import --check` as generated, never executes untrusted model shell strings, and fails closed until a human replaces the stubs with approved commands.

### 6. Tablet entry points

**Choice:** `onix-sketch-swarm` defaults to `--region`. The `Sketch to Swarm` desktop entry runs `--region --voice`; its actions cover the newest Rnote sketch, the clipboard image, a silent region, and `--stop-voice`, which interrupts the recording early. Voice notes stop on their own after `ONIX_SKETCH_VOICE_SECONDS` (20).

**Rationale:** Launcher taps and long-press actions need no keyboard, and a bounded recording ends even if nobody taps stop.

## Risks

- A remote `$ONIX_VISION_URL` receives the sketch and intent. The default stays on loopback.
- `rnote-cli` and `xournalpp` exports run inside the user session; a corrupt file fails the capture with the tool's message.
- Plans from small local vision models may be shallow. The card shows the compiler (`vision model …` or `offline template`) so the reviewer knows what to expect.
- The worktree branches from the canonical checkout's `HEAD`, which may not be `main`.

## Alternatives Considered

### Always require Lattice without a CLI fallback

Rejected. `onix-sketch-swarm` runs the reviewed `sketch-to-cairn.ncl` workflow via `lattice run --allow-local-effects` whenever Lattice is present, and falls back to chaining the identical three stage binaries directly when Lattice is unavailable.

### Let the model write the Markdown directly

Rejected. Free-form Markdown from a vision model breaks the Cairn headings too often; rendering from a validated plan keeps the scaffold well-formed.
