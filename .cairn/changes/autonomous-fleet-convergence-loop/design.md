## Context

Once `unify-onixos-fleet-services`, `cutover-fleet-to-iroh-transport`, `gate-onixos-fleet-in-chaoscontrol`, and `cutover-physical-hosts-to-onixos` are in place, every physical host runs a typed, Mantle-backed OnixOS closure over cryptographic Iroh transport, and every candidate change is pre-validated in a deterministic 3-node ChaosControl hypervisor cohort.

The final step is connecting these components into an autonomous, self-healing, git-driven convergence loop that continuously eliminates drift, shrinks regressions, and enforces measurable superiority over Kubernetes across memory footprint, consensus overhead, deployment safety, and zero-trust transport.

## Decisions

### Decision: Pure `#![no_std]` Reconciler + Typed Lattice Orchestration

**Choice:** Keep all drain, quorum (`quorum_size = n/2 + 1`), and uncertain-outcome halt logic inside `kiln-fleet-core` (`#![no_std]`, zero wall-clock assumptions), while `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl` handles least-privilege capability orchestration across build, ChaosControl gate, benchmark scorecard, and rollout nodes.

**Rationale:** Separates deterministic decision logic (verifiable via property tests and `kiln-sim`) from side-effectful IO (bounded by Lattice authority declarations).

### Decision: Quantitative Invariant Scorecard as a Hard Promotion Gate

**Choice:** Define the 100x-vs-K8s scorecard contracts in `benchmarks/fleet-vs-k8s/{contract,cohort,report-contract}.ncl` and execute live probes in `benchmarks/fleet-vs-k8s/run.nu`. Every report is BLAKE3-hashed and validated against `report-contract.ncl` via `nickel export`.

**Rationale:** Prevents silent regressions (such as RSS bloat, idle Raft commit storms, or accidental Tailscale re-introduction) from slipping into production during autonomous hillclimbing.

### Decision: Failure-Trace Feedback Loop

**Choice:** Route any `kiln.failure-trace.v1` emitted by `chaoscontrol-fleet-gate.ncl` or a rolled-back `fleet-rollout.ncl` wave directly into the intake queue of `k8s-100x-hillclimb.ncl`.

**Rationale:** Turns every distributed failure into a deterministic regression test and automated repair input rather than a manual pager alert.

## Risks / Trade-offs

- **Autonomous promotion runaway:** An unbounded hillclimb loop could churn hosts if promotion criteria are noisy. Mitigated by requiring strictly improving or all-pass scorecard verdicts, per-host `DisruptionBudget` cooldown windows, and fail-closed ChaosControl gating.
- **Partial migration honesty:** During early waves before all hosts and daemons finish cutover, several scorecard axes (such as `kiln-fleet` RSS `<100 MiB`, zero-Tailscale dataplane, or ChaosControl guest artifact availability) are not yet met. Mitigated by explicit `pending_migration` / `over_budget` / `unavailable` axis states so the loop never mistakes an unmigrated axis for a passing one.
