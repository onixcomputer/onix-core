## Pair clamps

- [x] [serial] Probe the floor on both pairs at 4K. r[onix.britton-mac-pro.pair-clamp]
  - x264 4K8: 0.4 → 0.3 ms (0.894×), CPU 3.04 → 2.90. AV1 4K10: 1.8 → 1.6 (0.916×), CPU 17.03 → 16.06. Sizes matched.
- [x] [serial] Build the exact launchers and verify outputs, gates and rejections. r[onix.britton-mac-pro.pair-clamp]
  - The `ylflknfl` closure changes only the two pair links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 152. Targeted `nixfmt` and the ShellCheck builds passed.
  - H.264 pair, three rotations at 4K8: 363.6 → 321.8 ms (0.885×), CPU 3.02 → 2.92; two at 1080: 190.7 → 168.1 (0.882×). AV1 pair, three at 4K10: 1744.7 → 1616.5 (0.927×), CPU 17.11 → 16.16; two at 1080: 1028.7 → 983.5 (0.956×). Sizes and PSNR identical throughout.
- [ ] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.pair-clamp]
