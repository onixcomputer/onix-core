## Context

`brittonr/chaoscontrol` provides a deterministic KVM hypervisor (`chaoscontrol-vmm`) and coverage-guided fault-injection explorer (`chaoscontrol-explore`) capable of booting real Linux guests with virtualized clocks, deterministic RNG, virtio-net fault injection, and disk power-cut simulation. Meanwhile, `onixresearch/kiln` defines `kiln.failure-trace.v1` for deterministic replay in `kiln-sim`, and `brittonr/aspen` exposes Molten Raft quorum assertions.

Currently, no gate connects an `onix-core` OnixOS generation closure (`onixos-gen-manifest.json`) to a 3-node ChaosControl cohort before physical deployment. This change establishes that bridge as a fail-closed Lattice gate.

## Decisions

### Decision: Share a Single Upstream Cohort Contract (`contracts/onixos-fleet-cohort/profile.ncl`)

**Choice:** Define the 3-node cohort topology (`node-a`, `node-b`, `node-c`), virtualized Iroh fault profiles, disk/power-cut windows, and the 6 mandatory assertions once in `brittonr/chaoscontrol` `contracts/onixos-fleet-cohort/profile.ncl`, and import/reference it from `onix-core` (`workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl`) and `brittonr/aspen` (`workflows/molten-chaoscontrol-gate.ncl`).

**Rationale:** Ensures the exact same contract governs ChaosControl VMM execution, Aspen Molten consensus gating, and `onix-core` release promotion. Negative fixtures (`fixtures/invalid/*.invalid.ncl`) prevent weakened fault budgets or disabled assertions from silently passing.

### Decision: Fail-Closed Receipt Chaining with `kiln.failure-trace.v1` Shrink Output

**Choice:** Require `chaoscontrol-fleet-gate.ncl` to bind its `PASS` receipt to the exact BLAKE3 `onixos-gen-manifest.json` digest it tested, and on any failure to shrink the trace and emit a `kiln.failure-trace.v1` artifact rather than a transient log.

**Rationale:** Downstream `fleet-rollout.ncl` cannot deploy an untested closure, and `k8s-100x-hillclimb.ncl` can automatically ingest `kiln.failure-trace.v1` to dispatch targeted bug-fix swarms with deterministic reproducers.

### Decision: Honest Reporting of Unbuilt Guest Artifacts

**Choice:** Until the deterministic `vmlinux` + OnixOS guest `initrd` artifacts are built in the local store, both `chaoscontrol-fleet-gate.ncl` and `benchmarks/fleet-vs-k8s/run.nu` report `artifact_build_required` / `pending_migration` rather than synthesizing a green `PASS`.

**Rationale:** Enforces zero-theater verification—no physical cutover (`cutover-physical-hosts-to-onixos`) may proceed on a mock or skipped hypervisor check.

## Risks / Trade-offs

- **Hypervisor runtime budget:** Full coverage-guided exploration across 3 full systemd guests is compute-intensive. Mitigated by tiered exploration budgets: a fast deterministic smoke seed set for PR gates and deep multi-hour exploration in the continuous `k8s-100x-hillclimb.ncl` loop.
- **Virtio-net / GRUB trial reboot fidelity:** Certain Iroh relay-kill or GRUB EFI variable rollback paths may require follow-up Rust VMM hooks in `brittonr/chaoscontrol`. Tracked explicitly in `brittonr/chaoscontrol/.cairn/changes/add-onixos-iroh-molten-fleet-cohort/`.
