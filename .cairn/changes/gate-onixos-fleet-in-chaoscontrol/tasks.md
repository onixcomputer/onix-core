## Phase 1: Upstream Cohort Contract & Guest Hooks

- [ ] [parallel] Align `onix-core` gate inputs with `brittonr/chaoscontrol` `contracts/onixos-fleet-cohort/profile.ncl` and verify valid/invalid Nickel fixtures pass/fail as specified linked to r[onix.chaoscontrol_fleet_gate.cohort_contract].
- [ ] [parallel] Align Molten Raft invariant assertions with `brittonr/aspen` `workflows/molten-chaoscontrol-gate.ncl` linked to r[onix.chaoscontrol_fleet_gate.six_invariants].

## Phase 2: Deterministic 3-Node Cohort Boot & Fault Injection

- [ ] [serial] Build deterministic OnixOS 3-node guest artifacts (`vmlinux`, `initrd`, rootfs) from `onixos-gen-manifest.json` and boot `node-a`, `node-b`, `node-c` under `chaoscontrol-explore` linked to r[onix.chaoscontrol_fleet_gate.cohort_contract].
- [ ] [serial] Execute all 6 fault-injection invariant suites (Kiln Raft fencing, Molten consensus + snapshot integrity, GRUB `boot-commit` power-cut rollback, `DisruptionBudget` zero-downtime drain, Mantle CAS BLAKE3 corruption failover, zero-Tailscale Iroh-only liveness) linked to r[onix.chaoscontrol_fleet_gate.six_invariants].

## Phase 3: Deterministic Shrink, `kiln.failure-trace.v1` Replay & Gate Receipt

- [ ] [serial] Verify seeded fault injection shrinks to a minimal deterministic seed and emits a valid `kiln.failure-trace.v1` replayable by `kiln-sim` linked to r[onix.chaoscontrol_fleet_gate.failure_trace_replay].
- [ ] [serial] Run `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl`, verify BLAKE3-pinned `chaoscontrol-cohort-report.json` against `benchmarks/fleet-vs-k8s/run.nu`, and pass `cairn validate --strict` + `cairn gate` linked to r[onix.chaoscontrol_fleet_gate.receipt_binding].
