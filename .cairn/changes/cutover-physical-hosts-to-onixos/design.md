## Context

`aspen2` is already declared and built as an OnixOS host in `onixos/inventory.ncl` (34 units, 124 store roots, sops artifacts verified). Meanwhile, `aspen1`, `aspen3`, and `britton-desktop` host active Kiln Fleet, Mantle CAS, Herdr, and Cloud Hypervisor Molten Raft VMs (`molten-vm-a1-1`, `molten-vm-a3-1`, `molten-vm-bd1`).

Because `britton-desktop` currently hosts the primary Kiln Fleet controller and operator workstation, migrating it first would maximize blast radius. Ordering the cutover `aspen1` -> `aspen3` -> `britton-desktop` ensures that each step validates physical hardware, storage, Iroh networking, and Molten quorum failover on progressively more critical nodes while preserving full quorum throughout.

## Decisions

### Decision: Strict Ordered Wave (`aspen2` baseline -> `aspen1` -> `aspen3` -> `britton-desktop`)

**Choice:** Cut over one physical host per wave, requiring a full green live smoke window and archived Cairn evidence receipt before starting the next host.

**Rationale:** Preserves 2-of-3 Raft quorum across both Kiln Fleet and Aspen/Molten during every host reboot and prevents correlated multi-host outages.

### Decision: Mandatory ChaosControl Proof + `remote_ack` GRUB Rollback

**Choice:** `workflows/fleet-k8s-100x/fleet-rollout.ncl` refuses to execute `onix deploy` unless `onixos-gen-manifest.json` has a matching `PASS` receipt from `chaoscontrol-fleet-gate.ncl`. Every activation uses `onix deploy` with `remote_ack` GRUB trial boot so any failed health probe or hung network stack automatically reboots into the prior known-good generation.

**Rationale:** Eliminates unverified ad-hoc `switch-to-configuration` runs and guarantees unattended physical recoverability on headless nodes (`aspen1`, `aspen3`).

### Decision: Pre-Deploy Kiln `DisruptionBudget` Drain

**Choice:** Before switching a host, `fleet-rollout.ncl` drains active Kiln agent slots and waits for `kiln-fleet-core` drain quorum checks (`source_retire_permitted() == true`) before initiating `onix deploy`.

**Rationale:** Guarantees zero interrupted agent sessions and zero Raft quorum violations during OS cutover.

## Risks / Trade-offs

- **Hardware-specific drivers (AMD GPU/NPU on `aspen3`, desktop peripherals on `britton-desktop`):** ChaosControl virtualizes standard virtio hardware and cannot exercise physical GPU/USB4 firmware. Mitigated by `facterReportPath` hardware profiles, `aspen1` headless validation first, and automatic `remote_ack` GRUB rollback if post-boot hardware probes fail.
- **ESP free space on existing NixOS partitions:** Legacy NixOS generations can crowd `/boot`. Mitigated by enforcing the `<= 150 MiB` ESP budget in `onixos-gen-verify.ncl` and pruning stale NixOS boot entries before activating OnixOS.
