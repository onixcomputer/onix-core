## Why

Kubernetes clusters discover consensus bugs, network-partition split-brains, corrupt artifact rollouts, and reboot-rollback failures only after pushing changes to live production nodes. Even with NixOS/OnixOS immutable closures, testing a single host in isolation cannot prove that a 3-node fleet running Kiln Raft, Mantle CAS, Aspen/Molten Raft, and Iroh transport survives asymmetric partitions, relay kills, disk corruption, and mid-deploy power cuts.

Gating every candidate OnixOS fleet generation inside `brittonr/chaoscontrol`'s deterministic KVM hypervisor—booting a real 3-node OnixOS + Iroh + Kiln + Mantle + Aspen/Molten cohort under coverage-guided fault injection and shrinking any violation to a deterministic seed plus `kiln.failure-trace.v1` replay artifact—makes pre-deployment proof of distributed fleet invariants a hard CI gate before touching any physical machine.

## What Changes

- Consume upstream ChaosControl cohort contract `brittonr/chaoscontrol` `contracts/onixos-fleet-cohort/profile.ncl` (and workflow `workflows/chaoscontrol-onixos-cohort.ncl`, tracked in `brittonr/chaoscontrol/.cairn/changes/add-onixos-iroh-molten-fleet-cohort/`) plus Aspen's `brittonr/aspen` `workflows/molten-chaoscontrol-gate.ncl` (`.cairn/changes/integrate-molten-onixos-iroh-chaoscontrol/`).
- Wire `onix-core` Lattice gate `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` to consume the BLAKE3-pinned `onixos-gen-manifest.json` from `onixos-gen-verify.ncl` and run `chaoscontrol-explore` over a 3-node OnixOS cohort (`node-a`, `node-b`, `node-c`).
- Enforce 6 mandatory distributed safety and liveness invariants under deterministic fault injection (asymmetric partition, `iroh-relay` kill, packet reorder, disk/power-cut during `onix deploy` / `boot-commit`, CAS chunk corruption, and zero-Tailscale isolation):
  1. Kiln Raft fencing and linearizability safety
  2. Aspen/Molten Raft consensus and snapshot integrity
  3. Atomic `onix deploy` + GRUB `boot-commit` trial rollback on power-cut/health-check failure
  4. Zero-downtime `DisruptionBudget` host drain (no simultaneous quorum loss)
  5. Mantle CAS BLAKE3 corruption detection and peer failover
  6. Zero-Tailscale Iroh-only fleet liveness
- On any invariant violation, shrink to a minimal deterministic seed and emit a strict `kiln.failure-trace.v1` envelope replayable by `kiln-sim` and consumable by `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl`.

## Impact

- **Upstream Owners (Rising-Tide Mandate)**:
  - `brittonr/chaoscontrol`: owns deterministic KVM VMM, `chaoscontrol-explore`, `contracts/onixos-fleet-cohort/profile.ncl`, and `workflows/chaoscontrol-onixos-cohort.ncl`.
  - `brittonr/aspen`: owns `workflows/molten-chaoscontrol-gate.ncl` and Molten guest Raft invariant assertions.
  - `onixresearch/kiln`: owns `kiln.failure-trace.v1` schema (`kiln-sim` deterministic replay) and `kiln-fleet-core` drain invariants.
  - `onixresearch/mantle`: owns Mantle CAS BLAKE3 verification and peer failover behavior.
  - `onixcomputer/onix-modules`: owns ChaosControl guest probe hooks in `modules/molten-node.ncl` and `modules/iroh-fleet.ncl`.
- **Lattice Workflow Gate**: `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` (consumes `onixos-gen-manifest.json`, produces signed `chaoscontrol-cohort-report.json` + optional `kiln.failure-trace.v1`).
- **Files**:
  - `benchmarks/fleet-vs-k8s/{contract,cohort,report-contract}.ncl`, `benchmarks/fleet-vs-k8s/run.nu`
  - `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` (owned by sibling Lattice workflow slice)
  - `evidence/` receipts produced during gate runs
- **Testing**:
  - `nickel typecheck` and `nickel export` on `brittonr/chaoscontrol` `contracts/onixos-fleet-cohort/profile.ncl` (valid + invalid fixtures)
  - `lattice import --check workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl`
  - Deterministic `chaoscontrol-explore` cohort smoke run and `kiln-sim` replay of a seeded fault trace
