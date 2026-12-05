## Data preset clamp

- [x] [serial] Probe the floor on the four preset paths. r[onix.britton-mac-pro.preset-clamp]
  - zstd pack 0.2 → 0.2 ms, restore 0.2 → 0.2 ms; SHA 0.2 → 0.1 ms; JSON 0.1 → 0.1 ms. CPU fell on every path.
- [x] [serial] Build the exact launchers and verify bytes, gates and rejections. r[onix.britton-mac-pro.preset-clamp]
  - The `iix4an9j` closure changes only the three preset links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 145. Targeted `nixfmt` and the ShellCheck builds passed.
  - Three zstd rotations: pack installed 120.7 ms / 0.42 s CPU vs clamped 109.7 / 0.35, restore 110.2 / 0.29 vs 98.1 / 0.23; archive size 536884825 and restored digest matched.
  - Five rotations: SHA installed 235.2 / 0.86 vs 139.0 / 0.52 (0.591×); JSON 98.9 / 0.24 vs 78.8 / 0.22 (0.796×). A separate equality check compared installed and clamped outputs byte-for-byte for 16 SHA files and 24 JSON documents (both 1).
- [ ] [serial] Switch through Clan and repeat installed clamp checks and rollback. r[onix.britton-mac-pro.preset-clamp]
