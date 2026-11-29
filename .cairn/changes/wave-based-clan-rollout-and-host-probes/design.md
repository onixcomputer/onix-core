## Architecture

### Single-Trunk Clan Wrapper

`onix-deploy` remains a thin, zero-dependency control-plane shell around `clan machines update`:

1. **Pre-flight**: Verifies clean `onix-core` `main` (unless `--allow-dirty`/`--allow-branch`) and valid `1..=30m` machine claim lease.
2. **Claim & Cordon**: Acquires `<host> system` in Kiln (`<=30m`, unconditional `try...finally` + signal release) and cordons the host (`NoSchedule`) once Kiln's cordon endpoint is live, waiting for active Herdr attempts to drain up to a named timeout.
3. **Baseline Capture**: Captures `PREV_GEN` (`/nix/var/nix/profiles/system`) and pre-existing failed units via fish-safe `ssh -o BatchMode=yes <targetHost> sh -s` (auto-discovered from `inventory/core/machines.ncl`).
4. **Delegate to Clan**: Invokes `clan machines update <host> --flake <repo> --host-key-check accept-new --option builders ''` so Clan handles `clan.core.vars` SOPS generation/upload, build, closure copy, and activation natively.
5. **Canary Readiness Gate & Auto-Rollback**: Runs the host readiness probe (`kiln-factory-smoke` on `britton-desktop`; regression-aware failed-unit delta + `herdr-kiln` check on agent hosts). Any readiness failure or newly failed systemd unit immediately switches back to `$PREV_GEN`, halts subsequent waves, emits Rex OSC 7501 `error`, and releases the Kiln claim.

### Rollout Waves (Typed Nickel)

`inventory/core/rollout.ncl` declares ordered waves with named limits:
- `canary`: `[ "britton-desktop" ]`, `max_unavailable = 1`, `drain_timeout_secs = 300`, `readiness_timeout_secs = 120`
- `wave-1`: `[ "aspen3" ]`, `max_unavailable = 1`, `drain_timeout_secs = 300`, `readiness_timeout_secs = 120`
- `wave-2`: `[ "aspen1" ]`, `max_unavailable = 1`, `drain_timeout_secs = 300`, `readiness_timeout_secs = 120`

A Nickel contract enforces that every wave member exists in `inventory/core/machines.ncl`, appears in at most one wave, and has a non-empty `readiness_probe`.

### Probe Separation

- **Startup**: systemd unit activation / `switch-to-configuration` exit status.
- **Readiness**: host-level `kiln-factory-smoke` (coordinator) or `kiln-agent-readiness` (agent hosts: no newly failed units, `herdr-kiln` active if enabled, coordinator reachable). Controls whether Kiln uncordons the host for dispatch.
- **Liveness**: systemd `WatchdogSec` / `Restart=on-failure` per service. Never kills a warming service during startup.
