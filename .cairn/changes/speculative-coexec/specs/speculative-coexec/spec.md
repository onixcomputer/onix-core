# Spec: speculative-coexec

## ADDED Requirements

### Requirement: Headless britton-desktop provides fuse3 for Mantle and BranchFS
`britton-desktop` SHALL install `pkgs.fuse3` in `environment.systemPackages` so `fusermount3` is available to `mantle` and `branchfs` without requiring desktop tags.

### Requirement: Speculative failure triage and closure pre-warming run as typed Lattice DAGs
`workflows/speculative/fix-before-you-look.ncl` and `workflows/speculative/prewarm-closures.ncl` SHALL pass `lattice import --check` and invoke thin atomic helpers bounded inside `agents.slice`, emitting schema-v1 Decision Cards to `~/.local/state/onix-deck/cards/` without auto-committing to `main`.
