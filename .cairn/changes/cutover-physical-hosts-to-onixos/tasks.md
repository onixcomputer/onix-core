## Phase 1: Pre-Cutover Readiness & `aspen2` Baseline Lock

- [ ] [serial] Verify `aspen2` OnixOS generation passes `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` and `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` with matching BLAKE3 receipts linked to r[onix.physical_host_cutover.gate_prerequisite].
- [ ] [serial] Confirm ESP budget (`<= 150 MiB`), sops keys, and `remote_ack` GRUB trial-boot configuration for `aspen1`, `aspen3`, and `britton-desktop` linked to r[onix.physical_host_cutover.remote_ack_rollback].

## Phase 2: Ordered Physical Host Waves (`aspen1` -> `aspen3` -> `britton-desktop`)

- [ ] [serial] Cut over `aspen1` via `workflows/fleet-k8s-100x/fleet-rollout.ncl` (Mantle CAS over Iroh -> Kiln drain -> `onix deploy` `remote_ack` -> live smoke checks) and archive Cairn evidence receipt linked to r[onix.physical_host_cutover.ordered_waves].
- [ ] [serial] Cut over `aspen3` via `workflows/fleet-k8s-100x/fleet-rollout.ncl` after `aspen1` stabilizes and archive Cairn evidence receipt linked to r[onix.physical_host_cutover.ordered_waves].
- [ ] [serial] Cut over `britton-desktop` via `workflows/fleet-k8s-100x/fleet-rollout.ncl` after `aspen1` and `aspen3` hold healthy Kiln + Molten quorum and archive Cairn evidence receipt linked to r[onix.physical_host_cutover.ordered_waves].

## Phase 3: Fleet-Wide Convergence & Verification

- [ ] [serial] Run `nu benchmarks/fleet-vs-k8s/run.nu` confirming all 4 physical hosts report unified OnixOS generations, zero drift, and healthy Iroh/Molten/Kiln planes, then pass `cairn validate --strict` and `cairn gate` linked to r[onix.physical_host_cutover.live_smoke_evidence].
