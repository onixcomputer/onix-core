# Tasks

## 1. Ship the measured defaults

- [x] [serial] Flip the four defaults, build, and verify quality/bytes and wall time. r[onix.britton-mac-pro.x264] r[onix.britton-mac-pro.av1] r[onix.britton-mac-pro.avif] r[onix.britton-mac-pro.jpeg-xl]
  - The `dnbqi6gk` closure changes only the four launchers; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 175.
  - Three exact default rotations: x264 1080p 335.4 → 223.2 ms (0.666×, size +2.09%, PSNR 40.947 → 40.978), 4K 574.2 → 413.5 ms (0.720×, +2.51%, PSNR 42.242 → 42.278); AV1 1080p 1377.4 → 1253.4 ms (0.910×), 4K 2205.4 → 2005.8 ms (0.909×) with identical size and framemd5; AVIF 8-bit 592.8 → 579.9 ms (0.978×), 10-bit 719.1 → 702.3 ms (0.977×), byte-identical; JXL pack 569.7 → 539.8 ms (0.948×), archive identical.
- [ ] [serial] Deploy generation 176 through Clan and verify live plus rollback.

## Verification

- [x] Exact default pair on each fixture: x264 size within 3% and PSNR no lower, AV1 identical frames/size, AVIF and JXL byte-identical, wall at the recorded ratios.
