# Tasks

## 1. Ship the measured tile preset

- [x] [serial] Add the launcher, build it, and verify pixels, metadata, size and wall. r[onix.britton-mac-pro.tiff-png-tiles-zlibng]
  - The `2ymrfzx5` closure adds only `/etc/mac-pro-tiff-png-tiles`; the existing driver, opts file, profile, kernel, initrd, firmware and boot hook matched generation 156. Targeted `nixfmt`/ShellCheck passed after fixing the `output_files` and Nix-interpolation forms.
  - Five exact rotations on a 4096x4096 RGB TIFF with 16 workers: 445.9 → 142.1 ms (0.319×); 64 tiles; total bytes 28751872 vs 29024298 (-0.94%); the .dzi bytes and the decoded rgb48le pixel digest are identical.
- [ ] [serial] Deploy generation 157 through Clan and verify live plus rollback.

## Verification

- [ ] Exact pair over one 4096x4096 fixture: decoded pixels and .dzi identical, total tile bytes no larger, wall at most 0.85x.
