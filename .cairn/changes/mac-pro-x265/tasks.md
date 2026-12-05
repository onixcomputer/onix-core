## Mac Pro banked x265 render

- [x] [serial] Compare HEVC encoder thread budgets and select the pinned shape. r[onix.britton-mac-pro.x265]
  - Three rotated trials at 1080p60 / 4K30: stock 2848 / 1522 ms, pinned default 2781 / 1332, eight threads 1743 / 1065, twelve 1648 / 1125, sixteen 1615 / 1071. Median CPU was 25831 → 17899 / 13873 → 11725 ms; peak RSS was 892 / 1657 MiB at stock and 938 / 1916 MiB at eight threads.
  - Eight threads met both wall and CPU bounds with the smallest memory growth; twelve and sixteen traded more RSS for little extra speed. Select eight threads on CPUs 4–11.
- [x] [serial] Build the exact Mac-only launcher and verify quality and size stability. r[onix.britton-mac-pro.x265]
  - The `q8mf519g` closure adds only `/etc/mac-pro-x265`, depending on the same FFmpeg binary already on PATH. Existing `/etc`, profile, kernel, initrd, firmware and boot hook matched generation 111. Targeted `nixfmt` passed.
  - Six exact rotations gave stock → launcher medians of 2856.5 → 1691.0 ms at 1080p and 1438.4 → 1028.9 ms at 4K; median CPU fell from 26077 → 16947 and 13355 → 11621 ms, with peak RSS 889 → 925 MiB and 1655 → 1900 MiB. Source-referenced minimum plane PSNR was 37.990 both ways and 38.756 both ways, sizes matched stock byte counts, and repeated runs stayed within 0.5% in size.
- [x] [serial] Switch through Clan and repeat the installed render and rollback checks. r[onix.britton-mac-pro.x265]
  - `onix-deploy --backend clan` activated `39a0166881e1` as generation 112 in EFI slot 1 without a reboot or new failed units. Generation 111's profile and slot 2 payload, rescue files, management, storage and previous presets matched.
  - Six live rotations gave stock → launcher medians of 2908.3 → 1709.2 ms at 1080p and 1445.5 → 1041.9 ms at 4K; median CPU fell from 26715 → 17348 and 13622 → 11685 ms, with peak RSS 885 → 936 MiB and 1656 → 1957 MiB. Source PSNR was 37.990 / 37.990 and 38.756 / 38.756 dB, sizes matched stock, and repeat sizes stayed within 0.5%. Temporary fixtures were removed.
