# Design

## Pins

- asahi b170a074 → d01179ea; asahi nixpkgs 58d0d3e → e713fda; host nixpkgs unchanged.
- Kernel 6.18.60 → 7.3.7 (linux-asahi), u-boot 2026.07-3-asahi.

## Patch policy

The AQC113 patch reverses against 7.3.7 (the fix is upstream), so it is
dropped and its `r[impl]` marker documents the upstream location. The DART
patch applies cleanly. The Broadcom ID patch is validated by the build.

## Verification

1. Evaluate and build the target on the Mac Pro (aarch64) from the copied
   derivation.
2. Deploy generation 179, reboot, and check the boot, Tailscale, NVMe, GPU
   presets and a suite spot check (x264 wide, gblur, PDF, tiles).
3. Measure the idle-read latency for the record.
