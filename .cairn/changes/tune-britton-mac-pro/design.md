## Baseline

The 2023 Mac Pro (M2 Ultra) has 24 online CPUs across six frequency domains and about 189 GiB of usable RAM. The Asahi driver provides `/dev/dri/renderD128`, but `/run/opengl-driver` has no drivers. The booted kernel supports zram and LZ4; there is no active swap. Local Nix reports `max-jobs = 24` and `cores = 0` (all CPUs per build).

The CPU domains already use `schedutil`. The internal NVMe is using `mq-deadline`; discard is supported and `fstrim.timer` is active. Leave those policies alone: no workload measurements justify a governor or scheduler override.

## Approach

- Use NixOS `hardware.graphics.enable` to expose the pinned Mesa Asahi DRI and Vulkan drivers. Verify with a headless Vulkan query against the physical GPU, not just a package or file presence check.
- Use one LZ4 zram swap device with a 32 GiB logical size cap and no writeback device. It consumes RAM on demand; it does not preallocate 32 GiB or write swap to NVMe.
- Use six concurrent local Nix builds with three requested cores each. For builds honoring `NIX_BUILD_CORES`, that budgets 18 of 24 cores; it is not a CPU quota. Keep the sandbox, substitutions, and package compiler flags unchanged.

## Rollout

Build only the Mac generation from the previously deployed source plus this host module change. Before switching, compare the kernel, initrd, boot hook, and management configuration with the previous closure. Use Clan over pinned OpenSSH. Verify the new profile, GRUB entry, existing loader and rescue hashes, Tailscale peer, hardware Vulkan, swap, and Nix settings. Keep the previous system profile and the original rescue entry. No cold boot is part of this change.
