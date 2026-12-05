## Mac Pro banked x264 render

- [x] [serial] Compare encoder thread budgets and select the pinned shape. r[onix.britton-mac-pro.x264]
  - Three rotated trials: stock / pinned default / four / eight / twelve / sixteen encoder threads gave 549 / 420 / 1114 / 627 / 415 / 415 ms at 1080p and 479 / 416 / 1025 / 612 / 417 / 375 ms at 4K. Median CPU was 5563 → 2215 ms and 4306 → 1892 ms; peak RSS fell from 843 → 406 MiB and 1702 → 1301 MiB.
  - Four and eight threads were slower in wall time; twelve and sixteen did not beat the plain pinned process. Pinning alone lets x264 size its pool from the affinity mask, so select the plain pinned shape.
- [x] [serial] Build the exact Mac-only launcher and verify quality and determinism. r[onix.britton-mac-pro.x264]
  - The `7w705asq` closure adds only `/etc/mac-pro-x264`, depending on the same FFmpeg binary already on PATH. Existing `/etc`, profile, kernel, initrd, firmware and boot hook matched generation 108. Targeted `nixfmt` passed.
  - Six exact rotations on a 120-frame 1080p60 and 24-frame 4K30 source gave stock → launcher medians of 417.8 → 330.3 ms and 584.7 → 353.2 ms; median CPU fell from 4053 → 1762 ms and 4137 → 1528 ms, with peak RSS 835 → 518 MiB and 1811 → 1475 MiB. Source-referenced minimum plane PSNR was 37.535 / 37.580 dB and 38.201 / 38.206 dB, and file sizes were 0.85% and 3.7% smaller. Repeated runs stayed within 0.5% in size; frame-threaded output is not byte-reproducible, which the preset documents.
- [ ] [serial] Switch through Clan and repeat the installed render and rollback checks. r[onix.britton-mac-pro.x264]
