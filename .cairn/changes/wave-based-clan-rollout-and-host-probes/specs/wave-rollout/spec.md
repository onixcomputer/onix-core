# Wave-Based Clan Rollout and Host Probes Specification Delta

## Purpose

Make multi-host NixOS deployment declarative, Clan-native, regression-gated, and self-healing across `onix-core` without adopting Kubernetes container infrastructure.

## ADDED Requirements

### Requirement: Host deployments delegate vars and activation to Clan behind Kiln guardrails

r[onix.rollout.clan_wrapper] `onix-deploy <host>` MUST enforce clean `onix-core` `main` pre-flight, acquire a bounded `<=30m` Kiln `<host> system` claim with unconditional release on exit or signal, resolve `deploy.targetHost` from `inventory/core/machines.ncl`, and delegate vars upload, build, copy, and activation to `clan machines update` when `clan` is available.

#### Scenario: Clan deploy preserves vars and rolls back on readiness regression

r[onix.rollout.clan_wrapper.rollback]
- GIVEN a clean `onix-core` `main` checkout and a reachable target host with baseline `PREV_GEN`
- WHEN `onix-deploy <host>` runs `clan machines update` and the post-switch readiness probe fails or detects a newly failed systemd unit
- THEN `onix-deploy` immediately switches the host back to `PREV_GEN`, releases the Kiln claim, emits Rex OSC 7501 `error`, and exits non-zero

### Requirement: Rollout waves are validated in typed Nickel and halt on failure

r[onix.rollout.waves] `inventory/core/rollout.ncl` MUST declare ordered rollout waves whose hosts exist in `inventory/core/machines.ncl`, appear in at most one wave, and specify explicit `max_unavailable`, `drain_timeout_secs`, and `readiness_timeout_secs` bounds; a failed or rolled-back host MUST halt all subsequent waves.

#### Scenario: Duplicate or unknown host in rollout waves fails evaluation

r[onix.rollout.waves.contract]
- GIVEN `inventory/core/rollout.ncl` lists a host absent from `inventory/core/machines.ncl` or duplicated across waves
- WHEN Nickel contract validation runs
- THEN evaluation fails naming the offending host and wave

### Requirement: Readiness and liveness probes are separated per host role

r[onix.rollout.probes] Coordinator and agent hosts MUST distinguish startup completion, readiness for Kiln fleet dispatch (regression-aware failed-unit check plus role smoke probe), and systemd liveness restarts so warming hosts are neither killed prematurely nor fed work before passing readiness.

#### Scenario: Pre-existing transient failed unit warns without false rollback

r[onix.rollout.probes.baseline]
- GIVEN a host already has a pre-existing failed unit recorded before switch
- WHEN activation succeeds and no additional systemd unit enters `failed`
- THEN readiness logs a warning for the pre-existing unit and passes without rolling back
