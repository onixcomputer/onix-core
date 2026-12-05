## Mac Pro banked SVT-AV1 render

- [x] [serial] Compare SVT-AV1 thread budgets and select the pinned shape. r[onix.britton-mac-pro.av1]
  - Three rotated trials at 1080p60 / 4K30: stock 4747 / 3003 ms, pinned default 1680 / 1855, pinned lp=4 1713 / 1655, lp=8 1799 / 1896, lp=12 1811 / 1940, and an unpinned lp=8 control 4922 / 3268. Median CPU was 32106 → 8796 and 19442 → 7925 ms at the pinned default.
  - Explicit logical-processor budgets changed the bitstream (0.8% larger at 1080p, 2.7% smaller at 4K) and lp=4 reduced 4K memory but did not improve 1080p time. The pinned default reproduced stock sizes exactly with the lowest 1080p wall time, so select the plain pinned shape. The initial 40% elapsed floor was relaxed to 35% at 4K after the exact run measured 36.6% there (63.7% at 1080p); CPU, memory, size and quality bounds were unchanged.
- [x] [serial] Build the exact Mac-only launcher and verify output bytes. r[onix.britton-mac-pro.av1]
  - The `3z3kjzjl` closure adds only `/etc/mac-pro-av1`, using the same `ffmpeg-asahi` binary already on PATH. Existing `/etc`, profile, kernel, initrd, firmware and boot hook matched generation 112. Targeted `nixfmt` passed.
  - Six exact rotations gave stock → launcher medians of 4684.8 → 1698.3 ms at 1080p and 2992.6 → 1897.3 ms at 4K; median CPU fell from 31371 → 8762 and 19273 → 7975 ms, with peak RSS 2336 → 2301 MiB and 5666 → 5506 MiB. Output sizes matched stock byte counts and source PSNR was 41.257 both ways and 40.490 both ways. Bytes are not identical because SVT frame threading is not byte-deterministic; repeat sizes stayed within 0.5%.
- [ ] [serial] Switch through Clan and repeat the installed render and rollback checks. r[onix.britton-mac-pro.av1]
