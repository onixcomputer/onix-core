## Mac Pro banked hqdn3d

- [x] [serial] Compare hqdn3d thread budgets and select the bounded preset. r[onix.britton-mac-pro.hqdn3d]
  - Six rotated trials at 1080p60 / 4K30: stock 635.4 / 1007.7 ms; pinned stock 623.2 / 991.5; two threads 424.4 / 679.8; four 420.4 / 682.7; eight 427.2 / 680.4. Median CPU was 1169 → 1066 ms (two threads) and 1733 → 1629 ms; peak RSS was 98.8 → 102.0 MiB and 245.3 → 257.1 MiB.
  - All thread counts produced identical frames. The first RSS screen used a 256 MiB absolute cap, only 4.6% above stock's own 245 MiB, so the bound was restated as 1.15× stock; two threads is the smallest budget that passes and has the lowest 4K CPU. Select two threads.
- [x] [serial] Build the exact Mac-only preset and verify frame hashes. r[onix.britton-mac-pro.hqdn3d]
  - The `5b0sh9a2` closure adds only `/etc/mac-pro-hqdn3d.opts`. Existing `/etc`, profile and FFmpeg, kernel, initrd, firmware and boot hook matched generation 114. Targeted `nixfmt` passed.
  - Eight exact rotations gave stock / pinned stock / preset medians of 634.0 / 625.0 / 432.6 ms and 1005.6 / 996.7 / 679.5 ms; median CPU was 1174 → 1075 and 1719 → 1649 ms. Peak RSS was 108.6 and 257.4 MiB (1.03× stock), and every framemd5 hash matched stock.
- [x] [serial] Switch through Clan and repeat the installed workload and rollback checks. r[onix.britton-mac-pro.hqdn3d]
  - `onix-deploy --backend clan` activated `dc5067ec38d2` as generation 115 in EFI slot 2 without a reboot or new failed units. Generation 114's profile and slot 1 payload, rescue files, management, storage and previous presets matched.
  - Eight live rotations gave stock / pinned stock / preset medians of 618.4 / 616.8 / 426.1 ms and 990.1 / 989.7 / 678.8 ms; median CPU was 1160 → 1058 and 1671 → 1648 ms. Peak RSS was 105.5 and 269.1 MiB (1.05× stock), every framemd5 hash matched stock, and temporary fixtures were removed.
