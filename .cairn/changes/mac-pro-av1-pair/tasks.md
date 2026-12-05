## Paired AV1 renderer

- [x] [serial] Probe serial versus dual-bank AV1 renders. r[onix.britton-mac-pro.av1-pair]
  - 1080p8: serial 1.7 ms / 8.45 s CPU, paired 0.9 / 8.38 (0.503×); 4K10 serial 4.2 / 18.91, paired 2.1 / 19.02 (0.510×). Per-file sizes matched serial, so ship the pair with one four-worker instance per bank.
  - An early attempt with 96-frame 1080p fixtures inside an 8 GiB unit was OOM-killed by the cgroup; the qualified runs use smaller fixtures and 10–12 GiB limits, and the receipt records the ~7 GiB 4K pair requirement.
- [x] [serial] Build the exact launcher and verify outputs, failure handling and both depths. r[onix.britton-mac-pro.av1-pair]
  - The `5iyrsdd5` closure adds only `/etc/mac-pro-av1-pair`; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 136. Targeted `nixfmt` and the ShellCheck launcher build passed.
  - Two exact rotations. 1080p8: serial 1681.2 ms / 8.32 s CPU vs paired 892.0 / 8.41 (0.531×), sizes 1391315/1374157 and PSNR 41.846/41.807 equal to serial. 4K10: 4106.4 / 18.76 vs 2073.4 / 18.94 (0.505×), sizes 2760564/2758459 and PSNR 42.289/42.242 equal. Wrong operand counts, unknown flags and duplicate outputs exited 64; existing or unreadable inputs exited 66.
- [x] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.av1-pair]
  - `onix-deploy --backend clan` activated `ccd9daa8a6cf` as generation 137 in the second boot slot without a reboot or new failed units. Generation 136's profile and closure, the rescue and management assets, and both slot payloads matched; this addition leaves the kernel and initrd byte-identical, and `/etc/mac-pro-av1-pair` is the only changed readback.
  - Two live rotations. 1080p8: serial 1693.2 ms / 8.28 s CPU vs paired 865.9 / 8.36 (0.511×), sizes and PSNR identical to serial. 4K10: 4189.4 / 19.00 vs 2066.9 / 18.82 (0.493×), sizes and PSNR identical. Rejection codes matched staging, and fixtures were removed.
