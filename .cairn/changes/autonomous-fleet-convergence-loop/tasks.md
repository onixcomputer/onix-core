## Phase 1: Executable 100x-vs-K8s Invariant Scorecard

- [ ] [parallel] Author typed Nickel contracts `benchmarks/fleet-vs-k8s/contract.ncl`, `cohort.ncl`, and `report-contract.ncl` enforcing RSS `<100 MiB`, `0` idle Raft no-ops, `0` drift, Mantle CAS peer hit rate, Iroh dataplane, ChaosControl gate, Aspen/Molten replication, and BLAKE3 evidence digest linked to r[onix.autonomous_fleet_convergence.scorecard_contract].
- [ ] [parallel] Implement pure Nushell live probe runner `benchmarks/fleet-vs-k8s/run.nu` that reports unmigrated axes honestly as `pending_migration` or `unavailable`, computes BLAKE3 digest, and validates output against `report-contract.ncl` linked to r[onix.autonomous_fleet_convergence.honest_scorecard].

## Phase 2: Autonomous Hillclimb & Convergence Wiring

- [ ] [serial] Wire `workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl` to ingest ready Cairn tasks, `kiln.failure-trace.v1` envelopes, and `vein` seam hotspots, dispatch scoped Kiln swarms, and gate candidates on `onixos-gen-verify.ncl` + `chaoscontrol-fleet-gate.ncl` + `benchmarks/fleet-vs-k8s/run.nu` linked to r[onix.autonomous_fleet_convergence.closed_loop].
- [ ] [serial] Connect gate-passing candidates to `workflows/fleet-k8s-100x/fleet-rollout.ncl` using `kiln-fleet-core` pure drain/reconcile, Mantle CAS over Iroh, and Aspen/Molten replication health checks linked to r[onix.autonomous_fleet_convergence.strict_promotion].

## Phase 3: End-to-End Verification & Archive

- [ ] [serial] Run `nickel typecheck` on all `benchmarks/fleet-vs-k8s/*.ncl`, `nu --ide-check 10 benchmarks/fleet-vs-k8s/run.nu`, live `nu benchmarks/fleet-vs-k8s/run.nu`, and `cairn validate --strict` + `cairn gate` across the entire 5-change DAG linked to r[onix.autonomous_fleet_convergence.closed_loop].
