## Phase 1: Clan Packaging and Rollout Contract

- [ ] [serial] Install wasm-capable `clan-cli` in `britton-desktop` and `aspen3` `environment.systemPackages` so `onix-deploy` defaults to `--backend clan` from any shell. r[onix.rollout.clan_wrapper]
- [ ] [serial] Add `inventory/core/rollout.ncl` and its Nickel contract in `inventory/core/contracts.ncl` defining `canary` (`britton-desktop`), `wave-1` (`aspen3`), and `wave-2` (`aspen1`) with explicit timeouts and `max_unavailable`. r[onix.rollout.waves] r[onix.rollout.waves.contract]
- [ ] [parallel] Add positive and negative Nickel contract fixtures testing valid waves, unknown hosts, duplicate hosts, and out-of-range timeouts. r[onix.rollout.waves.contract]

## Phase 2: Readiness Probes and Wave Executor

- [ ] [serial] Package `kiln-agent-readiness` in `modules/kiln-fleet/agent-host.nix` separating startup, readiness, and liveness checks on agent hosts. r[onix.rollout.probes]
- [ ] [serial] Wire wave execution (`onix-deploy --wave <name|all>`) into `onix-deploy` with Kiln cordon/drain pre-switch, Fleet Disruption Budget check, auto-rollback on regression, and wave halt on failure. r[onix.rollout.clan_wrapper.rollback] r[onix.rollout.waves] r[onix.rollout.probes.baseline]

## Phase 3: Verification

- [ ] [serial] Evaluate `britton-desktop`, `aspen3`, and `aspen1` with `--option builders ''` and run dry-run wave plans. r[onix.rollout.waves]
- [ ] [serial] Execute canary + wave-1 live rollout and confirm `status.observedRev` matches `spec.targetRev` in Kiln. r[onix.rollout.clan_wrapper] r[onix.rollout.probes]
