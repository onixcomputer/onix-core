## AV1 default parallelism

- [x] [serial] Probe the 8-bit default with lp=4, lp=8 and auto. r[onix.britton-mac-pro.av1]
  - 1080p60: auto 1469.1 ms / 7.78 s CPU / 1958 MiB; lp4 1409.8 / 7.76 / 1287; lp8 1491.1 / 7.81 / 2150.
  - 4K30: auto 2031.3 / 8.51 / 5564; lp4 1692.6 / 8.22 / 3186; lp8 1991.4 / 8.51 / 5698. Sizes and PSNR matched, so apply lp=4:pin=1 on every depth.
- [x] [serial] Build the exact launcher and verify 8-bit and 10-bit gates. r[onix.britton-mac-pro.av1]
  - The `43glhhwk` closure changes only the `mac-pro-av1` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 133. Targeted `nixfmt` passed.
  - Two exact rotations. 1080p8 installed 1494.5 ms / 7.80 s CPU / 2166 MiB vs new 1392.6 / 7.73 / 1269; 4K8 1981.4 / 8.52 / 5566 vs 1707.6 / 8.25 / 3223; 1080p10 1057.2 vs 1038.0. Sizes and PSNR matched in every pair (matroska segment UIDs differ by mux), and invalid flags exited 64.
- [x] [serial] Switch through Clan and repeat installed AV1 checks and rollback. r[onix.britton-mac-pro.av1]
  - `onix-deploy --backend clan` activated `4851f4d7a772` as generation 134 in the first boot slot without a reboot or new failed units. Generation 133's profile and closure, the rescue and management assets, and both slot payloads matched; this link-only change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-av1` is the only changed readback.
  - After activation the installed link is the new launcher, so the live check fingerprints the pinned shape instead of re-running the old one: two rotations gave 1424.7 ms / 1295 MiB at 1080p8, 1704.8 / 2998 at 4K8 and 1062.6 at 1080p10, matching the staged lp4 arm (1392.6 / 1269, 1707.6 / 3223, 1038.0) and far below the staged auto arm (2166 and 5566 MiB). Sizes and PSNR matched, and rejection codes matched staging.
