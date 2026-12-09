## Why

Manual host deployments, ad-hoc drift repair, and reactive incident firefighting keep infrastructure teams trapped in Kubernetes-style YAML churn and manual toil. Even after OnixOS unification, Iroh transport cutover, ChaosControl gating, and physical host migration are complete, those primitives only deliver a "100x Better Than Kubernetes" operating model when closed into a continuous, git-driven, zero-downtime autonomous convergence and hillclimbing loop.

Wiring `kiln-fleet-core`'s pure `#![no_std]` drain and reconciliation state machine, Mantle CAS content-addressed closure distribution over Iroh, ChaosControl deterministic hypervisor gating, and Aspen/Molten replicated state into the Lattice factory workflow `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl`—measured continuously by `benchmarks/fleet-vs-k8s/run.nu`—enables autonomous fleet convergence where every change is proven before touching hardware and every failure trace feeds back into automated repair.

## What Changes

- Close the git-driven autonomous fleet convergence loop via Lattice workflow `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl`:
  - **Intake**: Reads the next ready Cairn task, any `kiln.failure-trace.v1` emitted by ChaosControl or live incidents, or `vein` seam hotspots.
  - **Synthesis**: Dispatches a bounded Kiln agent swarm over scoped Kiln claims (`kiln-fleet-core` pure reconciler).
  - **Proof**: Runs `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` + `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` + `benchmarks/fleet-vs-k8s/run.nu`.
  - **Promotion**: Promotes only strictly gate-passing candidates via `workflows/fleet-k8s-100x/fleet-rollout.ncl` (Mantle CAS over Iroh -> Kiln `DisruptionBudget` drain -> `onix deploy` `remote_ack` -> Aspen/Molten replication verification).
- Enforce the quantitative 100x-vs-K8s invariant scorecard (`benchmarks/fleet-vs-k8s/contract.ncl`, `cohort.ncl`, `report-contract.ncl`, `run.nu`) on every hillclimb iteration:
  - Control-plane RSS `< 100 MiB` per core daemon (`kiln-fleet`, `mantle-cas`, `iroh-ssh`, `herdr-iroh`)
  - `0` idle Raft no-op commits
  - `0` drifted hosts across the physical cohort
  - High Mantle CAS peer hit rate over Iroh (`>= 90%`)
  - Iroh-primary dataplane (zero Tailscale control-plane dependency)
  - ChaosControl 3-node cohort gate `PASS`
  - Aspen/Molten Raft consensus and snapshot replication healthy
  - BLAKE3 evidence digest pinned in every report

## Impact

- **Upstream Owners (Rising-Tide Mandate)**:
  - `onixresearch/kiln`: owns `kiln-fleet-core` pure `#![no_std]` drain/reconcile engine, zero-idle-Raft sweep guards, and `kiln.failure-trace.v1` intake.
  - `onixresearch/mantle`: owns Mantle CAS over Iroh peer-to-peer closure replication and hit-rate telemetry.
  - `brittonr/chaoscontrol`: owns deterministic 3-node cohort gate (`contracts/onixos-fleet-cohort/profile.ncl`) and trace shrinking.
  - `brittonr/aspen`: owns Molten Raft consensus, snapshot replication, and `benchmarks/molten-100x/`.
  - `onixcomputer/onix-modules`: owns typed OnixOS fleet modules and `onixos-boot-commit` rollback.
- **Lattice Workflow Gate**: `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl` (orchestrates `onixos-gen-verify.ncl`, `chaoscontrol-fleet-gate.ncl`, `benchmarks/fleet-vs-k8s/run.nu`, and `fleet-rollout.ncl`).
- **Files**:
  - `benchmarks/fleet-vs-k8s/{contract,cohort,report-contract}.ncl`, `benchmarks/fleet-vs-k8s/run.nu`
  - `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl` (owned by sibling Lattice workflow slice)
  - `evidence/` (BLAKE3-pinned convergence and scorecard receipts)
- **Testing**:
  - `nickel typecheck` across `benchmarks/fleet-vs-k8s/*.ncl`
  - `nu --ide-check 10 benchmarks/fleet-vs-k8s/run.nu` and live execution of `nu benchmarks/fleet-vs-k8s/run.nu`
  - `lattice import --check workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl`
  - End-to-end dry-run hillclimb iteration verifying strict promotion gating
