## JXL clamps

- [x] [serial] Probe the floor on pack, restore and pair. r[onix.britton-mac-pro.jxl-clamp]
  - Pack 0.3 → 0.2 ms (0.729×), CPU 0.963 → 0.500. Restore 0.2 → 0.1 (0.661×). Pair 0.3 → 0.2 (0.737×). Outputs identical.
- [x] [serial] Build the exact launchers and verify bytes, gates and rejections. r[onix.britton-mac-pro.jxl-clamp]
  - The `l7ii144v` closure changes only the two JXL links; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 151. Targeted `nixfmt` and the ShellCheck builds passed.
  - Five pack rotations: installed 251.2 ms / 0.57 s CPU vs clamped 224.3 / 0.46 (0.893×), archive digest identical. Five restore rotations: 165.9 / 0.53 vs 120.5 / 0.35 (0.726×), exact reconstruction. Three pair rotations: 280.0 / 1.28 vs 231.7 / 0.95 (0.827×), outputs identical.
- [ ] [serial] Switch through Clan and repeat installed JXL checks and rollback. r[onix.britton-mac-pro.jxl-clamp]
