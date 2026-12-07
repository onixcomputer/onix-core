## Why

Asking an agent about "this" still means hand-pasting the focused window, clipboard, branch and prior decisions. Approvals, rejections and overrides of agent output are the strongest signal of engineering taste, yet they leave no durable record and never feed back into memory.

## What Changes

- Add `onix-ctx`, a bounded (< 500 ms typical, 2 s mneme cap) collector of focused window, redacted clipboard, git state and mneme recall on Linux/Niri and macOS.
- Add `onix-ask`, which wraps a short intent in that context and routes it to local Qwen/Underclass, the focused Herdr agent, a scoped `omp` turn, or stdout.
- Add `onix-taste` with a schema-versioned taste journal (`~/.local/state/onix-mneme/taste-events.jsonl`), summaries, rule distillation into mneme documents, decision cards for new rules, and causal recall.
- Add the Lattice DAG `workflows/ambient/taste-distill.ncl` (summary → distill → condition → decision card) and a daily Linux user timer that distills only past the last watermark.

## Impact

- **Files**: `inventory/home-profiles/brittonr/base/ambient-context.nix`, `inventory/home-profiles/brittonr/base/ambient-context/`, `workflows/ambient/taste-distill.ncl`.
- **Hosts**: every brittonr Home Manager profile (aspen3, britton-desktop, britton-air); the timer is Linux-only.
- **Testing**: py_compile, temp-state smoke runs of all three tools against a synthetic mneme workspace, `lattice import --check`, Linux and Darwin toplevel evaluation, local package builds.
