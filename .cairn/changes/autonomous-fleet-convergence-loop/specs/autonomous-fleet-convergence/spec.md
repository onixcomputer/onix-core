# Autonomous Fleet Convergence Loop Specification Delta

## Purpose

Close the git-driven, zero-downtime autonomous fleet convergence loop ("100x Better Than Kubernetes") by combining `kiln-fleet-core` pure drain/reconciliation, Mantle CAS closure replication over Iroh, ChaosControl deterministic hypervisor gating, Aspen/Molten replicated state, and the executable `benchmarks/fleet-vs-k8s/` invariant scorecard under `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl`.

## ADDED Requirements

### Requirement: 100x-vs-K8s invariant thresholds are enforced by typed Nickel contracts

r[onix.autonomous_fleet_convergence.scorecard_contract] `benchmarks/fleet-vs-k8s/contract.ncl`, `cohort.ncl`, and `report-contract.ncl` MUST declare typed Nickel contracts checking control-plane RSS (`< 100 MiB`), idle Raft no-op commits (`0`), host drift count (`0`), Mantle CAS peer hit rate, Iroh vs Tailscale dataplane status, ChaosControl cohort gate status, Aspen/Molten consensus/replication health, and a 64-hex-character BLAKE3 evidence digest.

#### Scenario: Valid scorecard report passes Nickel contract validation

r[onix.autonomous_fleet_convergence.scorecard_contract.valid]
- GIVEN a JSON scorecard emitted by `benchmarks/fleet-vs-k8s/run.nu` with all required axis fields and a valid BLAKE3 digest
- WHEN `nickel export` validates the report against `benchmarks/fleet-vs-k8s/report-contract.ncl`
- THEN contract validation succeeds cleanly

#### Scenario: Malformed or unsigned scorecard report fails closed

r[onix.autonomous_fleet_convergence.scorecard_contract.invalid]
- GIVEN a report missing a required axis, containing an invalid status enum, or carrying a non-BLAKE3 digest
- WHEN `nickel export` validates the report against `benchmarks/fleet-vs-k8s/report-contract.ncl`
- THEN contract validation fails with a non-zero exit code

### Requirement: Live scorecard runner reports unmigrated axes honestly

r[onix.autonomous_fleet_convergence.honest_scorecard] `benchmarks/fleet-vs-k8s/run.nu` MUST probe live local and fleet endpoints using pure Nushell and MUST mark any unmigrated, unreachable, or over-budget axis honestly (`pending_migration`, `unavailable`, `fail`, or `over_budget`) rather than synthesizing `pass`.

#### Scenario: Live probe during partial migration emits honest non-PASS verdict

r[onix.autonomous_fleet_convergence.honest_scorecard.partial]
- GIVEN a fleet where `kiln-fleet` still binds Tailscale or exceeds `100 MiB` RSS and ChaosControl guest artifacts are not yet built
- WHEN `nu benchmarks/fleet-vs-k8s/run.nu` executes
- THEN the runner records real measured values, marks unmigrated axes as `pending_migration` or `fail`, computes a real BLAKE3 digest, validates against `report-contract.ncl`, and prints an honest overall verdict

### Requirement: Hillclimb loop integrates intake, proof, and rollout fail-closed

r[onix.autonomous_fleet_convergence.closed_loop] `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl` MUST read ready Cairn tasks, `kiln.failure-trace.v1` envelopes, or `vein` seam hotspots, dispatch scoped Kiln swarms, and evaluate every candidate through `onixos-gen-verify.ncl`, `chaoscontrol-fleet-gate.ncl`, and `benchmarks/fleet-vs-k8s/run.nu`.

#### Scenario: Failed ChaosControl gate feeds `kiln.failure-trace.v1` back to intake

r[onix.autonomous_fleet_convergence.closed_loop.feedback]
- GIVEN a candidate patch that fails `chaoscontrol-fleet-gate.ncl`
- WHEN `k8s-100x-hillclimb.ncl` processes the gate output
- THEN promotion is blocked and the emitted `kiln.failure-trace.v1` is queued for deterministic reproduction and repair

### Requirement: Autonomous promotion requires all gates green and zero quorum loss

r[onix.autonomous_fleet_convergence.strict_promotion] `k8s-100x-hillclimb.ncl` MUST invoke `workflows/fleet-k8s-100x/fleet-rollout.ncl` ONLY when `onixos-gen-verify.ncl`, `chaoscontrol-fleet-gate.ncl`, and `benchmarks/fleet-vs-k8s/run.nu` all report `PASS`, executing zero-downtime `kiln-fleet-core` drain, Mantle CAS over Iroh replication, and Aspen/Molten health verification.

#### Scenario: Strictly passing candidate promotes cleanly across the fleet

r[onix.autonomous_fleet_convergence.strict_promotion.promote]
- GIVEN a candidate with `PASS` receipts from `onixos-gen-verify.ncl`, `chaoscontrol-fleet-gate.ncl`, and `benchmarks/fleet-vs-k8s/run.nu`
- WHEN `k8s-100x-hillclimb.ncl` enters the promotion stage
- THEN `fleet-rollout.ncl` converges each host one wave at a time with zero downtime and archives a BLAKE3-pinned convergence receipt
