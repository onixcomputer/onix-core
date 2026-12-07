# Design: Speculative co-execution engine

- All multi-stage orchestration lives in Lattice Nickel DAGs (`workflows/speculative/fix-before-you-look.ncl`, `workflows/speculative/prewarm-closures.ncl`), validated with `lattice import --check`.
- Each stage is a thin, ShellCheck-clean atomic `pkgs.writeShellApplication` helper communicating via JSON over stdout/files.
- Sandboxes prefer `branchfs` CoW mounts with graceful fallback to `onix-worktree-gc new`.
- Verified fixes emit schema-v1 Decision Cards to `~/.local/state/onix-deck/cards/` rather than auto-mutating `main`.
- Background timers run in `agents.slice` with `Nice=15`, `IOSchedulingClass=idle`, and `MemoryHigh=8G`.
