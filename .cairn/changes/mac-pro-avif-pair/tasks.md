## Paired AVIF encoder

- [x] [serial] Probe serial versus dual-bank lossless encodes. r[onix.britton-mac-pro.avif-pair]
  - Two 4K 16-bit PNGs at depth 10: serial 1.8 ms / 4.85 s CPU / 477 MiB; paired 0.9 / 4.99 / 478 (0.520×). Combined output digests matched and sizes were 18860189/18941898, so ship the pair with eight workers per bank.
- [x] [serial] Build the exact launcher and verify byte identity, both depths and rejections. r[onix.britton-mac-pro.avif-pair]
  - The `p2s8gdw3` closure adds only `/etc/mac-pro-avif-pair`; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 137. Targeted `nixfmt` and the ShellCheck launcher build passed.
  - Two exact rotations per depth. 8-bit: serial 1602.5 ms / 4.01 s CPU vs paired 786.8 / 3.93 (0.491×), combined digest identical. 10-bit: 1737.4 / 4.85 vs 850.7 / 4.77 (0.490×), digest identical. Wrong operand counts, unknown flags and unknown depths exited 64; existing outputs exited 66 and a duplicate output exited 64.
- [ ] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.avif-pair]
