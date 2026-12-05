## AVIF tile layout

- [x] [serial] Probe tile layouts under the clamp. r[onix.britton-mac-pro.avif] r[onix.britton-mac-pro.avif-pair]
  - 4K10: 2×2 0.8 ms / 18860189 bytes; 1×1 1.6; 4×2 0.7 / 18862306; 4×4 0.7 / 18868829. CPU flat. Adopt 4×2.
- [x] [serial] Build the exact launchers and verify pixels, size, gates and rejections. r[onix.britton-mac-pro.avif] r[onix.britton-mac-pro.avif-pair]
  - The `43inqpg4` closure changes only the two AVIF links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 154. Targeted `nixfmt` and the ShellCheck builds passed.
  - Three exact rotations each. Single 4K10: 797.4 → 720.1 ms (0.903×), size 18862306 (+0.011%), decoded PNG identical. Pair 4K10: 800.1 → 721.8 (0.902×), sizes 18862306/18943904 (+0.011%), decoded PNGs identical. CPU flat.
- [x] [serial] Switch through Clan and repeat installed AVIF checks and rollback. r[onix.britton-mac-pro.avif]
  - `onix-deploy --backend clan` activated `75b7177b6af4` as generation 155 in the second boot slot without a reboot or new failed units. Generation 154's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the two AVIF links are the only changed readbacks.
  - The deploy ran from a shared clone at the change commit because trunk carries other agents' uncommitted edits; the clone's toplevel matched the qualified closure. Live single 718.7 ms and pair 722.4 ms match the staged arms, sizes are the new 4×2 values, and decoded PNGs are identical.
