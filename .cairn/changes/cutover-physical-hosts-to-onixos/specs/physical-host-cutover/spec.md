# Physical Host OnixOS Cutover Specification Delta

## Purpose

Migrate physical fleet hosts `aspen1`, `aspen3`, and `britton-desktop` onto unified OnixOS generations (building on `aspen2`), strictly gated by `onixos-gen-verify.ncl` and `chaoscontrol-fleet-gate.ncl` receipts, Kiln `DisruptionBudget` drains, and `onix deploy` `remote_ack` automatic GRUB rollback.

## ADDED Requirements

### Requirement: Physical host deployment is fail-closed gated by generation and ChaosControl receipts

r[onix.physical_host_cutover.gate_prerequisite] `workflows/fleet-k8s-100x/fleet-rollout.ncl` MUST verify signed `PASS` receipts from both `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` and `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` bound to the exact BLAKE3 `onixos-gen-manifest.json` digest before initiating any host mutation.

#### Scenario: Missing or mismatched ChaosControl receipt blocks rollout

r[onix.physical_host_cutover.gate_prerequisite.block]
- GIVEN a candidate `onixos-gen-manifest.json` without a matching `PASS` `chaoscontrol-cohort-report.json`
- WHEN `workflows/fleet-k8s-100x/fleet-rollout.ncl` is invoked for `aspen1`, `aspen3`, or `britton-desktop`
- THEN the workflow fails closed before replicating closures or draining the host

### Requirement: Physical cutover proceeds in strict ordered single-host waves

r[onix.physical_host_cutover.ordered_waves] Physical hosts MUST be cut over sequentially in the order `aspen1` -> `aspen3` -> `britton-desktop` (following `aspen2`), with at most one host draining or rebooting at any instant so Kiln and Aspen/Molten maintain continuous quorum.

#### Scenario: Concurrent cutover of a second host is denied by `DisruptionBudget`

r[onix.physical_host_cutover.ordered_waves.budget]
- GIVEN `aspen1` is actively draining or awaiting `remote_ack` boot commit
- WHEN an operator or automation attempts to drain `aspen3`
- THEN Kiln `DisruptionBudget` rejects the drain (`source_retire_permitted() == false`) until `aspen1` returns healthy

### Requirement: Every physical activation uses `remote_ack` GRUB trial-boot rollback

r[onix.physical_host_cutover.remote_ack_rollback] Every physical host activation MUST use `onix deploy` with `remote_ack` GRUB trial boot so that if post-boot smoke checks fail or control-plane reachability is lost before `onixos-boot-commit`, the host automatically rolls back to its previous known-good generation.

#### Scenario: Failed smoke check triggers automatic rollback

r[onix.physical_host_cutover.remote_ack_rollback.trigger]
- GIVEN a newly booted OnixOS generation on `aspen1` that fails `kiln_machines`, Mantle CAS, Molten Raft, or Iroh peer RTT smoke checks
- WHEN `fleet-rollout.ncl` withholds `remote_ack`
- THEN the host rolls back to its prior generation and `fleet-rollout.ncl` records a `ROLLBACK` receipt without advancing to `aspen3`

### Requirement: Completed host waves emit verifiable live smoke evidence

r[onix.physical_host_cutover.live_smoke_evidence] After each successful host cutover, `fleet-rollout.ncl` MUST record a BLAKE3-hashed Cairn evidence receipt capturing `kiln_machines` drift (`0`), Mantle CAS health, Molten Raft quorum health, and Iroh peer RTT.

#### Scenario: Successful wave produces archived evidence receipt

r[onix.physical_host_cutover.live_smoke_evidence.receipt]
- GIVEN `aspen1`, `aspen3`, or `britton-desktop` completes `onixos-boot-commit` and passes all live smoke checks
- WHEN `fleet-rollout.ncl` finalizes the wave
- THEN a BLAKE3-pinned receipt is written under `evidence/` and reflected by `benchmarks/fleet-vs-k8s/run.nu`
