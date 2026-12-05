## AVIF tile layout

- [x] [serial] Probe tile layouts under the clamp. r[onix.britton-mac-pro.avif] r[onix.britton-mac-pro.avif-pair]
  - 4K10: 2×2 0.8 ms / 18860189 bytes; 1×1 1.6; 4×2 0.7 / 18862306; 4×4 0.7 / 18868829. CPU flat. Adopt 4×2.
- [x] [serial] Build the exact launchers and verify pixels, size, gates and rejections. r[onix.britton-mac-pro.avif] r[onix.britton-mac-pro.avif-pair]
  - The `43inqpg4` closure changes only the two AVIF links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 154. Targeted `nixfmt` and the ShellCheck builds passed.
  - Three exact rotations each. Single 4K10: 797.4 → 720.1 ms (0.903×), size 18862306 (+0.011%), decoded PNG identical. Pair 4K10: 800.1 → 721.8 (0.902×), sizes 18862306/18943904 (+0.011%), decoded PNGs identical. CPU flat.
- [ ] [serial] Switch through Clan and repeat installed AVIF checks and rollback. r[onix.britton-mac-pro.avif]
