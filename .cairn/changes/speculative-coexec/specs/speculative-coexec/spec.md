# Spec: speculative-coexec

## ADDED Requirements

### Requirement: Headless britton-desktop provides privileged fuse3 wrapper for Mantle and BranchFS
`britton-desktop` SHALL enable `programs.fuse.enable = true` (alongside `programs.fuse.userAllowOther = true` and `pkgs.fuse3` in `environment.systemPackages`) so NixOS installs the setuid `/run/wrappers/bin/fusermount3` wrapper (`security.wrappers ? fusermount3 == true`) for `mantle` and `branchfs` without requiring desktop tags.

### Requirement: Speculative failure triage and closure pre-warming run as typed Lattice DAGs
`workflows/speculative/fix-before-you-look.ncl` and `workflows/speculative/prewarm-closures.ncl` SHALL pass `lattice import --check` and invoke thin atomic helpers bounded inside `agents.slice`, emitting private (`0600`) schema-v1 Decision Cards to `~/.local/state/onix-deck/cards/` without auto-committing to `main`.

### Requirement: Speculative execution enforces local-only diagnosis, pinned Git revisions, digest-pinned approval, and private creation-record teardown
- Probing and pre-warming SHALL evaluate pinned `git+file://<repo>?rev=<HEAD>` flake references (never `path:`) and redact/cap logs.
- Diagnosis SHALL read cited repository files strictly as tracked regular Git blobs at `base_rev` (`git show`), keep inference local-only (loopback Qwen) unless `SPECULATIVE_ALLOW_PROVIDER_EGRESS=1` is explicitly set, and store state under `0700`/`0600` private permissions.
- Verification SHALL mark runtime unit failures without an explicit regression check as `pending` (never `verified`) and refuse base/digest drift.
- Decision Cards SHALL pin `base_rev` and `patch_sha256` and invoke `speculative-apply-card`, which fails closed on digest mismatch, HEAD drift, symlinked patches, or dirty worktrees before applying the exact reviewed bytes.
- Sandbox teardown SHALL accept only `--id <id>`, look up its private `$state_dir/sandboxes/<id>.json` creation record, and enforce canonical containment (`realpath -m`) and exact `speculative-branchfs-<id>.service` unit identity.
- Periodic timers SHALL gate on `ConditionFileIsExecutable` and skip cleanly (exit 0) if `lattice` is absent or lacks `--allow-local-effects`, and transient failures SHALL record backoff-retryable attempt status.
