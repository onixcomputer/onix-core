## Paired AVIF encoder

- [x] [serial] Probe serial versus dual-bank lossless encodes. r[onix.britton-mac-pro.avif-pair]
  - Two 4K 16-bit PNGs at depth 10: serial 1.8 ms / 4.85 s CPU / 477 MiB; paired 0.9 / 4.99 / 478 (0.520×). Combined output digests matched and sizes were 18860189/18941898, so ship the pair with eight workers per bank.
- [x] [serial] Build the exact launcher and verify byte identity, both depths and rejections. r[onix.britton-mac-pro.avif-pair]
  - The `p2s8gdw3` closure adds only `/etc/mac-pro-avif-pair`; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 137. Targeted `nixfmt` and the ShellCheck launcher build passed.
  - Two exact rotations per depth. 8-bit: serial 1602.5 ms / 4.01 s CPU vs paired 786.8 / 3.93 (0.491×), combined digest identical. 10-bit: 1737.4 / 4.85 vs 850.7 / 4.77 (0.490×), digest identical. Wrong operand counts, unknown flags and unknown depths exited 64; existing outputs exited 66 and a duplicate output exited 64.
- [x] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.avif-pair]
  - `onix-deploy --backend clan` activated `89a83e73bb8a` as generation 138 in the first boot slot without a reboot or new failed units. Generation 137's profile and closure, the rescue and management assets, and both slot payloads matched; this addition leaves the kernel and initrd byte-identical, and `/etc/mac-pro-avif-pair` is the only changed readback.
  - Two live rotations per depth. 8-bit: serial 1554.9 ms / 3.94 s CPU vs paired 767.0 / 3.84 (0.493×), digest identical. 10-bit: 1759.7 / 4.88 vs 883.4 / 4.75 (0.502×), digest identical. Rejection codes matched staging, and fixtures were removed.
