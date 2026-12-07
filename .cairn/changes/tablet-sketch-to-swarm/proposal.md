# Proposal: Sketch to Swarm on the aspen3 tablet

## Why

aspen3 spends more time detached from its keyboard cover: Britton reads papers and draws in Rnote and Xournal++ with the stylus. A diagram drawn there has no path into the agent fleet except retyping it on the on-screen keyboard, and a Cairn change needs five files in a fixed shape before any worker can pick it up. Tablet mode should turn a sketch and a few spoken sentences into a staged change that the decision deck can approve with one tap.

## What Changes

- Add `sketch-capture`: grab a screen region (`slurp` + `grim`), an image, PDF page, Xournal++ or Rnote file, the newest Rnote/Xournal++/PNG export under `~/Notes`, `~/Documents` and `~/Pictures`, or the clipboard image; normalize it to a bounded PNG under `~/.local/state/onix-sketch/sessions/<id>/`; record and transcribe an optional voice intent (`pw-record` + `earwig transcribe`); retain the PNG in Mneme with `mneme image import` when the vault exists. r[onix.aspen3.sketch_swarm.capture]
- Add `sketch-compile` (Python standard library only): send the PNG and intent to an OpenAI-compatible vision endpoint (`$ONIX_VISION_URL`, default `http://127.0.0.1:8080/v1/chat/completions`), or build a deterministic template plan offline with `--dry-run`; write a complete Cairn change scaffold, a starter Lattice DAG when the sketch describes a pipeline, and a `change.diff` that creates both in the target repository. r[onix.aspen3.sketch_swarm.compile] r[onix.aspen3.sketch_swarm.offline]
- Emit a `sketch-cairn` Decision Card into `~/.local/state/onix-deck/cards/sketch-<id>.json` in the shared deck schema; its `approve_cmd` runs `sketch-compile promote`, which applies the diff to a fresh `onix-worktree-gc` worktree of the target repository on a `sketch/<id>` branch and commits it there. r[onix.aspen3.sketch_swarm.card] r[onix.aspen3.sketch_swarm.promote]
- Add `onix-sketch-swarm`, the tablet entry point, and a `Sketch to Swarm` launcher entry with actions for the other sources and for stopping a voice note. r[onix.aspen3.sketch_swarm.launcher]
- Add the typed Lattice DAG `workflows/multimodal/sketch-to-cairn.ncl` (capture → compile → emit card) and install it as `/etc/onix/workflows/multimodal/sketch-to-cairn.ncl`. r[onix.aspen3.sketch_swarm.workflow]

## Impact

- **Files**: `machines/aspen3/tablet-mode.nix` (imports the new module), `machines/aspen3/sketch-to-swarm.nix`, `machines/aspen3/sketch-to-swarm/{sketch-capture.sh,sketch-compile.py,onix-sketch-swarm.sh}`, `workflows/multimodal/sketch-to-cairn.ncl`.
- **Hosts**: aspen3 only.
- **Risk**: Sketches and voice intents go to whatever `$ONIX_VISION_URL` names; the default is loopback. Promotion commits on a local branch in a new worktree; it never pushes and never touches the canonical checkout's branch.
- **Non-goals**: Serving a vision model on aspen3, changing onix-deck or the Noctalia dock, dispatching Kiln work from the card, and pushing promoted branches.
- **Testing**: `shellcheck -s bash` and `python3 -m py_compile` on the helpers; a dry-run of a 1×1 PNG through capture, compile and card; a mock vision endpoint; `promote` against a scratch repository; `lattice import --check` on the workflow and on a generated DAG; the aspen3 toplevel evaluates and the helper packages build.

## Affected Specs

- `tablet-sketch-to-swarm`: capture, compile, offline mode, Decision Card, promotion, launcher and Lattice workflow.
