## Paired x264 renderer

- [x] [serial] Probe serial versus dual-bank renders. r[onix.britton-mac-pro.x264-pair]
  - Two 1080p8 fixtures: serial 0.5 ms / 2.76 s CPU, paired 0.3 / 2.75 (0.471×). Per-file sizes matched serial (1154795/1128873) and PSNR was identical, so ship the pair with automatic threads per bank.
- [x] [serial] Build the exact launcher and verify outputs, failure handling and both banks. r[onix.britton-mac-pro.x264-pair]
  - The `vwm2mdc6` closure adds only `/etc/mac-pro-x264-pair`; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 139. Targeted `nixfmt` and the ShellCheck launcher build passed.
  - Two exact rotations on two 1080p8 fixtures: serial 528.6 ms / 2.75 s CPU vs paired 257.9 / 2.73 (0.488×), per-file sizes 1154795/1128873 and PSNR 38.009/37.855 equal to serial. Wrong operand counts, unknown flags and duplicate outputs exited 64; existing or unreadable inputs exited 66.
- [ ] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.x264-pair]
