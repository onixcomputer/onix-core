## Paired x265 renderer

- [x] [serial] Probe serial versus dual-bank renders. r[onix.britton-mac-pro.x265-pair]
  - Two 1080p8 fixtures: serial 2.2 ms / 15.99 s CPU; paired 1.1 / 15.22 (0.496×). Per-file sizes matched the serial outputs (1543948 and 1511972), so ship the paired shape with bank 0 and bank 1.
- [x] [serial] Build the exact launcher and verify outputs, failure handling and both depths. r[onix.britton-mac-pro.x265-pair]
  - The `ifdvbc6a` closure adds only `/etc/mac-pro-x265-pair`; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 135. Targeted `nixfmt` and the launcher build (ShellCheck) passed.
  - Two exact rotations. 1080p8: serial 2219.4 ms / 15.85 s CPU vs paired 1153.6 / 15.70 (0.520×), per-file sizes 1543948/1511972 and PSNR 38.197/38.238 equal to serial. 1080p10: 1680.6 / 10.89 vs 842.7 / 10.20 (0.501×), sizes 827692/829801 and PSNR 38.306/38.280 equal. Wrong operand counts, unknown flags and duplicate outputs exited 64; an existing output and an unreadable input exited 66.
- [x] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.x265-pair]
  - `onix-deploy --backend clan` activated `59a661963f80` as generation 136 in the first boot slot without a reboot or new failed units. Generation 135's profile and closure, the rescue and management assets, and both slot payloads matched; this addition leaves the kernel and initrd byte-identical, and `/etc/mac-pro-x265-pair` is the only changed readback.
  - Two live rotations. 1080p8: serial 2332.0 ms / 16.15 s CPU vs paired 1134.4 / 15.53 (0.486×), per-file sizes and PSNR equal to serial (1543948/1511972, 38.197/38.238). 1080p10: 1552.8 / 10.24 vs 784.8 / 10.00 (0.505×), sizes 827692/829801 and PSNR 38.306/38.280 equal. Rejection codes matched staging, and fixtures were removed.
