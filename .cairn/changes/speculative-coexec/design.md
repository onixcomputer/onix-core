# Design: Speculative co-execution engine

- All multi-stage orchestration lives in Lattice Nickel DAGs (`workflows/speculative/fix-before-you-look.ncl`, `workflows/speculative/prewarm-closures.ncl`), validated with `lattice import --check`.
- Each stage is a thin, ShellCheck-clean atomic `pkgs.writeShellApplication` helper communicating via JSON over stdout/files (`speculative-redact`, `speculative-probe-failures`, `speculative-stage-sandbox`, `speculative-diagnose`, `speculative-verify`, `speculative-emit-card`, `speculative-apply-card`, `speculative-prewarm`, `speculative-coexec-run`).
- Probing and pre-warming pin `git+file://<repo>?rev=<HEAD>` (never `path:`), and diagnosis reads only tracked regular Git blobs at `base_rev` with secret redaction and local-only Qwen inference by default.
- Sandboxes require the setuid `/run/wrappers/bin/fusermount3` wrapper and clean working tree for `branchfs`, falling back to a detached `onix-worktree-gc new` worktree at `base_rev`; private creation records under `$state_dir/sandboxes/<id>.json` govern `--teardown --id <id>`.
- Verified fixes emit private (`0600`) schema-v1 Decision Cards with `base_rev` and `patch_sha256` pointing `actions.approve_cmd` at `speculative-apply-card`; runtime unit failures without a regression check are marked `pending`.
- Background timers run in `agents.slice` with `Nice=15`, `IOSchedulingClass=idle`, `MemoryHigh=8G`, `ConditionFileIsExecutable`, and clean `[skip]` exit when Lattice is absent or lacks `--allow-local-effects`.
