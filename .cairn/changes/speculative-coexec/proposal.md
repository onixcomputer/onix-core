# Proposal: Speculative co-execution engine & headless fuse3 fix

## Why
1. Removing the `desktop` tag from headless `britton-desktop` dropped `pkgs.fuse3`, breaking `kiln-factory-smoke` (`mantle.fusermount3: FUSE helper not found`).
2. Failure triage and host closure builds are currently reactive. Idle compute on headless `britton-desktop` can speculatively probe failures, stage minimal verified patches in CoW `branchfs` sandboxes via Lattice DAGs, emit `onix-deck` Decision Cards, and pre-warm host closures so deploys switch in seconds.

## What Changes
- Install `pkgs.fuse3` explicitly on headless `britton-desktop`.
- Add `machines/britton-desktop/speculative-coexec.nix` and 7 atomic leaf CLIs (`speculative-probe-failures`, `speculative-stage-sandbox`, `speculative-diagnose`, `speculative-verify`, `speculative-emit-card`, `speculative-prewarm`, `speculative-coexec-run`) bounded inside `agents.slice` (`Nice=15`, idle I/O, `MemoryHigh=8G`).
- Add typed Lattice Nickel DAGs `workflows/speculative/fix-before-you-look.ncl` and `workflows/speculative/prewarm-closures.ncl`.
