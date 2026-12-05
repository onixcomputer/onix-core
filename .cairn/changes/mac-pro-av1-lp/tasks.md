## AV1 default parallelism

- [x] [serial] Probe the 8-bit default with lp=4, lp=8 and auto. r[onix.britton-mac-pro.av1]
  - 1080p60: auto 1469.1 ms / 7.78 s CPU / 1958 MiB; lp4 1409.8 / 7.76 / 1287; lp8 1491.1 / 7.81 / 2150.
  - 4K30: auto 2031.3 / 8.51 / 5564; lp4 1692.6 / 8.22 / 3186; lp8 1991.4 / 8.51 / 5698. Sizes and PSNR matched, so apply lp=4:pin=1 on every depth.
- [x] [serial] Build the exact launcher and verify 8-bit and 10-bit gates. r[onix.britton-mac-pro.av1]
  - The `43glhhwk` closure changes only the `mac-pro-av1` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 133. Targeted `nixfmt` passed.
  - Two exact rotations. 1080p8 installed 1494.5 ms / 7.80 s CPU / 2166 MiB vs new 1392.6 / 7.73 / 1269; 4K8 1981.4 / 8.52 / 5566 vs 1707.6 / 8.25 / 3223; 1080p10 1057.2 vs 1038.0. Sizes and PSNR matched in every pair (matroska segment UIDs differ by mux), and invalid flags exited 64.
- [ ] [serial] Switch through Clan and repeat installed AV1 checks and rollback. r[onix.britton-mac-pro.av1]
