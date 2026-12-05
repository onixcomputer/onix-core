# Tasks

## 1. Ship the measured tile preset

- [x] [serial] Add the launcher, build it, and verify pixels, metadata, size and wall. r[onix.britton-mac-pro.tiff-png-tiles-zlibng]
  - The `2ymrfzx5` closure adds only `/etc/mac-pro-tiff-png-tiles`; the existing driver, opts file, profile, kernel, initrd, firmware and boot hook matched generation 156. Targeted `nixfmt`/ShellCheck passed after fixing the `output_files` and Nix-interpolation forms.
  - Five exact rotations on a 4096x4096 RGB TIFF with 16 workers: 445.9 → 142.1 ms (0.319×); 64 tiles; total bytes 28751872 vs 29024298 (-0.94%); the .dzi bytes and the decoded rgb48le pixel digest are identical.
- [x] [serial] Deploy generation 157 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `4a736198424d` as generation 157 in the second boot slot without a reboot or new failed units. Generation 156's profile and closure, kernel, initrd, firmware, boot hook and the existing opts file matched; the tile launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Three live rotations: installed preset 508.8 ms vs launcher 143.9 ms, 64 tiles, 28751872 bytes, .dzi and decoded pixels identical to staging.

## Verification

- [ ] Exact pair over one 4096x4096 fixture: decoded pixels and .dzi identical, total tile bytes no larger, wall at most 0.85x.
