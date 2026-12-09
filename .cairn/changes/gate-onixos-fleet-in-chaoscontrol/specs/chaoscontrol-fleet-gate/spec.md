# ChaosControl Deterministic Fleet Gate Specification Delta

## Purpose

Gate every candidate OnixOS fleet generation by booting a real 3-node OnixOS + Iroh + Kiln + Mantle + Aspen/Molten cohort inside `brittonr/chaoscontrol`'s deterministic KVM hypervisor, enforcing six distributed safety/liveness invariants under coverage-guided fault injection and shrinking violations to deterministic `kiln.failure-trace.v1` replay envelopes.

## ADDED Requirements

### Requirement: 3-node cohort topology is governed by a typed upstream ChaosControl contract

r[onix.chaoscontrol_fleet_gate.cohort_contract] `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` MUST evaluate the candidate `onixos-gen-manifest.json` against `brittonr/chaoscontrol` `contracts/onixos-fleet-cohort/profile.ncl` defining `node-a`, `node-b`, and `node-c` with zero Tailscale daemon present.

#### Scenario: Valid 3-node cohort profile is admitted for exploration

r[onix.chaoscontrol_fleet_gate.cohort_contract.valid]
- GIVEN a BLAKE3-pinned `onixos-gen-manifest.json` and valid `aspen-fleet-3node.ncl` fixture
- WHEN `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` validates the cohort contract
- THEN contract typechecking succeeds and passes exact VM, network, and fault parameters to `chaoscontrol-explore`

#### Scenario: Weakened cohort profile fails closed

r[onix.chaoscontrol_fleet_gate.cohort_contract.invalid]
- GIVEN a cohort profile with fewer than 3 voters, disabled fault windows, or omitted mandatory assertions
- WHEN `nickel export` evaluates the profile against `profile.ncl`
- THEN evaluation fails before any hypervisor run starts

### Requirement: Six distributed safety and liveness invariants are enforced under faults

r[onix.chaoscontrol_fleet_gate.six_invariants] Every ChaosControl fleet gate run MUST assert all six invariants under asymmetric partitions, `iroh-relay` kills, packet reordering, CAS chunk corruption, and mid-deploy power cuts: (1) Kiln Raft fencing safety, (2) Aspen/Molten Raft consensus and snapshot integrity, (3) atomic `onix deploy` + GRUB `boot-commit` rollback, (4) zero-downtime `DisruptionBudget` drain, (5) Mantle CAS BLAKE3 corruption failover, and (6) zero-Tailscale Iroh-only liveness.

#### Scenario: Power cut during `onix deploy` triggers deterministic GRUB rollback

r[onix.chaoscontrol_fleet_gate.six_invariants.rollback]
- GIVEN a 3-node ChaosControl cohort executing `onix deploy` on `node-b`
- WHEN the hypervisor injects a deterministic power cut before `boot-commit` completes
- THEN `node-b` boots back into its previous known-good generation while `node-a` and `node-c` maintain Kiln and Molten quorum

### Requirement: Any invariant violation shrinks to a replayable `kiln.failure-trace.v1`

r[onix.chaoscontrol_fleet_gate.failure_trace_replay] Whenever `chaoscontrol-explore` detects a violation of any cohort invariant, the gate MUST fail closed, shrink the counterexample to a deterministic seed, and emit a schema-valid `kiln.failure-trace.v1` envelope replayable by `kiln-sim`.

#### Scenario: Violation produces a deterministic reproducer envelope

r[onix.chaoscontrol_fleet_gate.failure_trace_replay.emit]
- GIVEN a seeded fault schedule that violates one of the six invariants
- WHEN `chaoscontrol-fleet-gate.ncl` runs
- THEN the workflow exits non-zero and writes a `kiln.failure-trace.v1` JSON artifact containing the shrunk seed, fault timeline, and failed assertion ID

### Requirement: Passing gate receipts are cryptographically bound to the tested closure

r[onix.chaoscontrol_fleet_gate.receipt_binding] A `PASS` `chaoscontrol-cohort-report.json` MUST record the exact BLAKE3 digest of the tested `onixos-gen-manifest.json`, the exploration seed range, and the cohort contract hash; if required hypervisor artifacts are absent, the gate MUST report `artifact_build_required` and MUST NOT emit `PASS`.

#### Scenario: Missing guest artifacts never produce a synthetic PASS

r[onix.chaoscontrol_fleet_gate.receipt_binding.honest]
- GIVEN a workspace where deterministic guest `vmlinux`/`initrd` artifacts have not yet been built
- WHEN the gate or `benchmarks/fleet-vs-k8s/run.nu` probes ChaosControl readiness
- THEN status is reported as `artifact_build_required` or `pending_migration` and downstream `fleet-rollout.ncl` refuses to promote
