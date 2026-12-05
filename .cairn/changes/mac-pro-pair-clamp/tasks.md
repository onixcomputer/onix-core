## Pair clamps

- [x] [serial] Probe the floor on both pairs at 4K. r[onix.britton-mac-pro.pair-clamp]
  - x264 4K8: 0.4 → 0.3 ms (0.894×), CPU 3.04 → 2.90. AV1 4K10: 1.8 → 1.6 (0.916×), CPU 17.03 → 16.06. Sizes matched.
- [x] [serial] Build the exact launchers and verify outputs, gates and rejections. r[onix.britton-mac-pro.pair-clamp]
  - The `ylflknfl` closure changes only the two pair links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 152. Targeted `nixfmt` and the ShellCheck builds passed.
  - H.264 pair, three rotations at 4K8: 363.6 → 321.8 ms (0.885×), CPU 3.02 → 2.92; two at 1080: 190.7 → 168.1 (0.882×). AV1 pair, three at 4K10: 1744.7 → 1616.5 (0.927×), CPU 17.11 → 16.16; two at 1080: 1028.7 → 983.5 (0.956×). Sizes and PSNR identical throughout.
- [x] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.pair-clamp]
  - `onix-deploy --backend clan` activated `2e246fecf189` as generation 153 in the second boot slot without a reboot or new failed units. Generation 152's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the two pair links are the only changed readbacks.
  - The deploy ran from a shared clone at the change commit because trunk carries other agents' uncommitted edits; the clone's toplevel matched the qualified closure. Live arms show the clamped shape: x264 4K 321.7 ms and AV1 4K 1600.0 ms, matching the staged clamped arms and with identical sizes and PSNR.
