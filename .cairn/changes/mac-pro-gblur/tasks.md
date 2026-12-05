## Mac Pro banked gblur

- [x] [serial] Compare gblur thread budgets and select the bounded preset. r[onix.britton-mac-pro.gblur]
  - Six rotated trials at 1080p60 / 4K30: stock 1700.6 / 2731.8 ms; pinned stock 1686.6 / 2735.5; two threads 993.4 / 1564.2; four 646.9 / 915.7; eight 558.7 / 795.3. Median CPU was 2635 → 2479 ms at four threads; peak RSS was 95.9 → 96.0 MiB and 252.3 → 265.1 MiB.
  - Four threads cut elapsed to 38% and 34% of stock with slightly lower CPU; eight was faster again but is not the smallest passing budget. All thread counts produced identical frames. Select four threads.
- [x] [serial] Build the exact Mac-only preset and verify frame hashes. r[onix.britton-mac-pro.gblur]
  - The `hk5ha4xy` closure adds only `/etc/mac-pro-gblur.opts`. Existing `/etc`, profile and FFmpeg, kernel, initrd, firmware and boot hook matched generation 115. Targeted `nixfmt` passed.
  - Eight exact rotations gave stock / pinned stock / preset medians of 1691.7 / 1685.3 / 637.8 ms and 2735.7 / 2733.9 / 936.7 ms; median CPU was 2388 → 2421 and 3704 → 3666 ms. Peak RSS was 97.0 and 253.9 MiB, and every framemd5 hash matched stock.
- [x] [serial] Switch through Clan and repeat the installed workload and rollback checks. r[onix.britton-mac-pro.gblur]
  - `onix-deploy --backend clan` activated `d73064ba5746` as generation 116 in EFI slot 1 without a reboot or new failed units. Generation 115's profile and slot 2 payload, rescue files, management, storage and previous presets matched.
  - Eight live rotations gave stock / pinned stock / preset medians of 1697.5 / 1687.2 / 623.4 ms and 2734.0 / 2734.9 / 927.7 ms; median CPU was 2628 → 2382 and 3701 → 3654 ms. Peak RSS was 97.7 and 253.8 MiB, every framemd5 hash matched stock, and temporary fixtures were removed.
