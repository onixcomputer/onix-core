# Disable NVMe APST at boot

## Why

The internal Apple NVMe enters an APST power state after about 100 ms idle;
the next O_DIRECT 64 KiB read costs ~892 us against ~167 us back-to-back
(measured, three rotations). Userspace cannot clear the feature (Set Features
0x0C returns EPERM), so the only reachable fix is the `nvme_core` module
parameter applied at probe time.

## What Changes

- Add `nvme_core.default_ps_max_latency_us=0` to the Mac Pro kernel command line.
- Nothing else changes; the parameter takes effect on the next boot and is
  undone by booting the previous generation.

## Impact

- Affected specs: `mac-pro-apst-off`
- Affected code: `machines/britton-mac-pro/configuration.nix`
