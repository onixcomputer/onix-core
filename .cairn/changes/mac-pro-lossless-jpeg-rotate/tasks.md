## Mac Pro lossless JPEG rotation

- [x] [serial] Screen native rotation and recover the original coefficients. r[onix.britton-mac-pro.lossless-jpeg-rotate]
  - The separate Apple NVMe completion-affinity trial did not qualify. Both nondefault modes had under 0.70 GB/s bulk throughput in the mixed-read screen versus 7.12 GB/s on the default. The original value 1 was restored, scratch was removed and storage health remained clean.
  - Two JPEG pairs gave 178.5 → 52.4 ms and 178.1 → 90.0 ms for FFmpeg re-encode versus native coefficient rotation. Both derivatives retained ICC, recovered coefficients after the inverse, and refused an existing target and an incomplete edge.
- [x] [serial] Build the exact Mac-only utility link and qualify native behavior. r[onix.britton-mac-pro.lossless-jpeg-rotate]
  - Four paired runs gave 161.9 → 53.7 ms and 206.3 → 98.6 ms. CPU fell from 0.172 → 0.053 s and 0.224 → 0.098 s. Native peak RSS was 138.77 and 280.39 MiB, below the respective software arms. Luma PSNR versus the decoded clockwise reference was 78.95 / 81.69 dB. ICC, inverse coefficients, reproducibility, edge and no-overwrite checks passed.
  - The `snnbcjw3` toplevel adds only `/etc/mac-pro-jpegtran`, pointing to the same cache-signed libjpeg-turbo 3.2.0 binary tested on the Mac. The kernel, initrd, boot hook, firmware, profile commands and runtime and management units match generation 72. Targeted formatting and guard syntax passed.
- [x] [serial] Activate through Clan and verify installed performance and retained rollback. r[onix.britton-mac-pro.lossless-jpeg-rotate]
  - `onix-deploy --backend clan` activated `c6ad46b0df15` as generation 73 in EFI slot 2. There was no reboot or failed unit. Generation 72, its slot 1 payload, the rescue assets, prior presets, storage policy and management matched the baseline.
  - Four installed pairs gave 152.5 → 59.2 ms and 175.1 → 90.3 ms, and 0.163 → 0.059 and 0.199 → 0.090 s process CPU. Native peaks were 138.94 and 280.83 MiB. Dimensions, ICC bytes, canonical inverse coefficients, exact staged digests, and the no-overwrite and incomplete-edge checks all passed. RAM scratch was removed.
