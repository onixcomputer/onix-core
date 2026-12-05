# Tasks

## 1. Ship the measured defaults

- [x] [serial] Flip the four defaults, build, and verify quality/bytes and wall time. r[onix.britton-mac-pro.x264] r[onix.britton-mac-pro.av1] r[onix.britton-mac-pro.avif] r[onix.britton-mac-pro.jpeg-xl]
  - The `dnbqi6gk` closure changes only the four launchers; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 175.
  - Three exact default rotations: x264 1080p 335.4 → 223.2 ms (0.666×, size +2.09%, PSNR 40.947 → 40.978), 4K 574.2 → 413.5 ms (0.720×, +2.51%, PSNR 42.242 → 42.278); AV1 1080p 1377.4 → 1253.4 ms (0.910×), 4K 2205.4 → 2005.8 ms (0.909×) with identical size and framemd5; AVIF 8-bit 592.8 → 579.9 ms (0.978×), 10-bit 719.1 → 702.3 ms (0.977×), byte-identical; JXL pack 569.7 → 539.8 ms (0.948×), archive identical.
- [x] [serial] Deploy generation 176 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `4478ee98bbf1` as generation 176 in the first boot slot without a reboot or new failed units. Generation 175's profile and closure, kernel, initrd, firmware and boot hook matched; the four launcher links are the only changed readbacks.
  - The deploy ran from a shared clone at the change contract commit; its toplevel matched the qualified closure. Two live default rotations: x264 0.227/0.223 s (size 1313750), AV1 1.257/1.260 s (3286067), AVIF 10-bit 0.698/0.703 s (62ff6e9b…), JXL 0.532/0.531 s (451eb7fc…).

## Verification

- [x] Exact default pair on each fixture: x264 size within 3% and PSNR no lower, AV1 identical frames/size, AVIF and JXL byte-identical, wall at the recorded ratios.
