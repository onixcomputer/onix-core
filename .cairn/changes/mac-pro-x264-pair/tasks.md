## Paired x264 renderer

- [x] [serial] Probe serial versus dual-bank renders. r[onix.britton-mac-pro.x264-pair]
  - Two 1080p8 fixtures: serial 0.5 ms / 2.76 s CPU, paired 0.3 / 2.75 (0.471×). Per-file sizes matched serial (1154795/1128873) and PSNR was identical, so ship the pair with automatic threads per bank.
- [x] [serial] Build the exact launcher and verify outputs, failure handling and both banks. r[onix.britton-mac-pro.x264-pair]
  - The `vwm2mdc6` closure adds only `/etc/mac-pro-x264-pair`; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 139. Targeted `nixfmt` and the ShellCheck launcher build passed.
  - Two exact rotations on two 1080p8 fixtures: serial 528.6 ms / 2.75 s CPU vs paired 257.9 / 2.73 (0.488×), per-file sizes 1154795/1128873 and PSNR 38.009/37.855 equal to serial. Wrong operand counts, unknown flags and duplicate outputs exited 64; existing or unreadable inputs exited 66.
- [x] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.x264-pair]
  - `onix-deploy --backend clan` activated `610c7100a63e` as generation 140 in the first boot slot without a reboot or new failed units. Generation 139's profile and closure, the rescue and management assets, and both slot payloads matched; this addition leaves the kernel and initrd byte-identical, and `/etc/mac-pro-x264-pair` is the only changed readback.
  - Two live rotations: serial 554.4 ms / 2.83 s CPU vs paired 260.3 / 2.74 (0.470×), sizes and PSNR identical to serial. Rejection codes matched staging, and fixtures were removed.
