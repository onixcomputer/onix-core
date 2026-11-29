## Why

NixOS host deployments across `britton-desktop`, `aspen3`, `aspen1`, and `britton-air` have suffered from branch drift, manual `switch-to-configuration` invocations that bypass `clan.core.vars`, orphaned 24-hour Kiln host claims, and pre-existing failed units obscuring deployment regressions. Adapting Kubernetes's wave-based rollout controller and Startup/Readiness/Liveness probe separation on top of `clan machines update` turns multi-host rollout into a single declarative, self-healing workflow.

## What Changes

- Standardize `onix-deploy <host>` as the thin guardrail wrapper around `clan machines update <host>` (`--backend auto|clan`), reading `deploy.targetHost` from `inventory/core/machines.ncl` and defaulting to `--option builders ''`.
- Install the wasm-capable `clan-cli` alongside `onix-deploy` and `onix-worktree-gc` in `britton-desktop` and `aspen3` `environment.systemPackages` so `onix-deploy` uses `clan machines update` from any shell.
- Define ordered rollout waves in typed Nickel (`inventory/core/rollout.ncl`): `canary` (`britton-desktop`), `wave-1` (`aspen3`), `wave-2` (`aspen1`), gated by per-host readiness probes and Kiln Fleet Disruption Budgets.
- Separate host and service health probes into Startup (boot/switch completion), Readiness (safe to receive Kiln/Herdr dispatch), and Liveness (systemd watchdog restart), with automatic `$PREV_GEN` rollback and wave halt on readiness regression.

## Impact

- **Files**: `inventory/core/rollout.ncl`, `inventory/core/contracts.ncl`, `machines/britton-desktop/configuration.nix`, `machines/aspen3/configuration.nix`, `modules/kiln-fleet/agent-host.nix`, `modules/kiln-fleet/coordinator.nix`.
- **Dependencies**: Consumes Kiln's cordon/drain, Fleet Disruption Budget, and machine `spec`/`status` drift APIs (`reconcile-machine-spec-and-drift`, `cordon-drain-taints-and-disruption-budgets`).
- **Non-goals**: Do not adopt Kubernetes runtime components (`etcd`, `kubelet`, `containerd`, CNI, YAML/Helm); preserve NixOS, Clan, systemd, Tailscale, and typed Nickel as the sole host runtime and configuration layer.
- **Testing**: `nix eval --option builders ''` on all wave hosts, negative Nickel contract checks for invalid waves/duplicate hosts, dry-run wave plans, and simulated readiness-probe failure proving automatic `$PREV_GEN` rollback and wave halt.
