## Context

`onix-core` already runs Cloud Hypervisor guests (`molten-vm-bd1`, `molten-vm-a1-1`, `molten-vm-a3-1`), and Kiln's `move-running-guest-workloads` checkpoints and restores paused Cloud Hypervisor VMs across compatible KVM hosts.

## Decisions

### Decision: MicroVM boundary instead of bare-metal CRIU
Isolating heavy coding-agent swarms inside a Cloud Hypervisor microVM gives a clean kernel/filesystem/network boundary for checkpoint/restore without CRIU fragility on host PTYs, D-Bus, or Nix store mounts.

### Decision: Tailscale identity inside the guest for transparent Rex reconnect
Because the guest owns its own Tailscale node and `rex-tailscale-serve` endpoint, restoring the VM on a different KVM host automatically re-registers its WireGuard endpoint and existing Kitty/Rio/`rex-android` clients reconnect without changing host labels.

## Risks / Trade-offs

- Requires compatible x86_64 CPU feature baseline across `britton-desktop`, `aspen1`, and `aspen3` (explicitly pinned in CH `--cpus` flags).
- Accelerator workloads (Tenstorrent P150x2, ROCm, CUDA) remain on bare-metal/Slurm/Lattice hosts rather than movable CPU microVMs.
