## Why

`aspen2` is the first physical host running OnixOS in `onix-core`, while the three primary fleet control-plane and workload hosts—`aspen1`, `aspen3`, and `britton-desktop`—remain on legacy NixOS/Clan deployments. Keeping physical hosts split across NixOS and OnixOS prevents full Mantle CAS closure convergence, forces dual module maintenance, and leaves production control-plane nodes outside the `onix deploy` + GRUB `remote_ack` automatic rollback safety net.

Cutting over `aspen1`, then `aspen3`, and finally `britton-desktop` (building on `aspen2`'s proven OnixOS baseline) under strict fail-closed ChaosControl replica proof, Kiln `DisruptionBudget` host drain, and `remote_ack` GRUB rollback completes the physical OS transition with zero fleet downtime.

## What Changes

- Execute ordered, one-host-at-a-time physical OnixOS cutover building on `aspen2`:
  1. `aspen1` (first non-`aspen2` compute & Molten cohort host)
  2. `aspen3` (secondary compute, NPU/GPU & Molten cohort host)
  3. `britton-desktop` (primary controller, Kiln Fleet coordinator, and operator workstation—migrated last after `aspen1`/`aspen3` prove stable)
- Enforce fail-closed pre-flight gating via Lattice workflow `workflows/fleet-k8s-100x/fleet-rollout.ncl`, which requires:
  - Signed `PASS` receipt from `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` (`onixos-gen-manifest.json` BLAKE3 match)
  - Signed `PASS` receipt from `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` (`chaoscontrol-cohort-report.json` bound to the exact manifest hash)
- Perform zero-downtime rollout per host: replicate closure via Mantle CAS over Iroh -> drain host via Kiln `DisruptionBudget` -> activate via `onix deploy` with `remote_ack` GRUB trial boot -> verify live smoke checks (`kiln_machines`, Mantle CAS, Molten Raft quorum, Iroh peer RTT) -> commit boot or auto-rollback to previous generation on failure -> record Cairn evidence receipt.

## Impact

- **Upstream Owners (Rising-Tide Mandate)**:
  - `onixcomputer/onix-modules`: owns OnixOS host assembly, `onixos-boot-commit`, and GRUB `remote_ack` trial-boot rollback semantics.
  - `brittonr/chaoscontrol`: owns pre-cutover deterministic 3-node replica proof (`contracts/onixos-fleet-cohort/profile.ncl`).
  - `onixresearch/kiln`: owns `DisruptionBudget` host drain and live `kiln_machines` health/drift verification.
  - `onixresearch/mantle`: owns BLAKE3-verified CAS closure replication to target hosts over Iroh.
  - `brittonr/aspen`: owns Molten Raft quorum health verification across host drains and reboots.
- **Lattice Workflow Gate**: `workflows/fleet-k8s-100x/fleet-rollout.ncl` (enforces receipt verification, Mantle CAS push, Kiln drain, `onix deploy` `remote_ack`, smoke checks, and automatic rollback).
- **Files**:
  - `onixos/inventory.ncl`, `flake-outputs/onixos.nix`, `evidence/` (per-host cutover receipts)
  - `benchmarks/fleet-vs-k8s/{contract,cohort,report-contract}.ncl`, `benchmarks/fleet-vs-k8s/run.nu`
- **Testing**:
  - `lattice import --check workflows/fleet-k8s-100x/fleet-rollout.ncl`
  - Dry-run `onix deploy` and `remote_ack` rollback verification inside ChaosControl prior to each host wave
  - Post-cutover live smoke checks and `nu benchmarks/fleet-vs-k8s/run.nu` scorecard verification after each host (`aspen1`, `aspen3`, `britton-desktop`)
