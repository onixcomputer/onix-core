# Move the Asahi pin to kernel 7.3.7

## Why

The Mac Pro's `nixos-apple-silicon` input was pinned to b170a074 (2026-11-28,
kernel 6.18.60). Upstream main is d01179ea (2026-12-04), carrying
linux-asahi 7.3.7 and a newer internal nixpkgs; its release notes include the
AQC113 filter fix that previously needed a local patch.

## What Changes

- `flake.nix`: pin `nixos-apple-silicon` to d01179ea.
- Drop the now-upstream `aqc113-filter-allocation.patch`; keep the DART and
  Broadcom ID patches (the DART patch applies cleanly; the Broadcom patch is
  checked at build time).
- Rebuild the Mac Pro system (kernel, modules, initrd, u-boot) and deploy.

## Impact

- Affected specs: `mac-pro-asahi-kernel-bump`
- Affected code: `flake.nix`, `flake.lock`, `machines/britton-mac-pro/configuration.nix`
