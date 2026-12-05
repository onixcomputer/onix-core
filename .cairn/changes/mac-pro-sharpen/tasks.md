## Mac Pro banked sharpen

- [x] [serial] Compare sharpen, blur and bilateral thread budgets and select the bounded preset. r[onix.britton-mac-pro.sharpen]
  - A quick probe measured banked unsharp (1.6–1.8× faster with flat CPU), gblur (2.9–3.2×) and bilateral (2.3×, but +10–16% CPU). Sharpening is the most broadly useful and keeps CPU flat; blur and bilateral stay out of scope.
  - Six rotated trials at 1080p60 / 4K30: stock 669.6 / 1045.4 ms; four threads 392.8 / 611.5 ms; eight threads 383.6 / 607.9 ms. Median CPU was 1198 → 1274 ms at four threads (six percent more) and +12.9% at eight threads on the 1080p layout, so eight exceeds the CPU bound. Peak RSS was 128.5 and 333.8 MiB. Select four threads.
- [x] [serial] Build the exact Mac-only preset and verify frame hashes. r[onix.britton-mac-pro.sharpen]
  - The `fzdkhp73` closure adds only `/etc/mac-pro-sharpen.opts`. Existing `/etc`, profile and FFmpeg, kernel, initrd, firmware and boot hook matched generation 110. Targeted `nixfmt` passed.
  - Eight exact rotations gave stock / pinned stock / preset medians of 669.3 / 648.2 / 405.1 ms and 1050.5 / 1029.8 / 621.6 ms; median CPU was 1199 → 1237 and 1769 → 1733 ms. Peak RSS was 129.3 and 339.5 MiB, and every framemd5 hash matched stock.
- [x] [serial] Switch through Clan and repeat the installed workload and rollback checks. r[onix.britton-mac-pro.sharpen]
  - `onix-deploy --backend clan` activated `5823dc45d7fe` as generation 111 in EFI slot 2 without a reboot or new failed units. Generation 110's profile and slot 1 payload, rescue files, management, storage and previous presets matched.
  - Eight live rotations gave stock / pinned stock / preset medians of 670.1 / 645.7 / 397.1 ms and 1042.7 / 1026.7 / 611.5 ms; median CPU was 1190 → 1264 and 1758 → 1714 ms. Peak RSS was 128.5 and 340.9 MiB, every framemd5 hash matched stock, and temporary fixtures were removed.
