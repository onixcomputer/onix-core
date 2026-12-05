## Mac Pro banked downscale

- [x] [serial] Compare scalers and thread budgets and select the bounded preset. r[onix.britton-mac-pro.downscale]
  - zscale (spline36) was memory-bound: six rotated trials showed 1.088 → 0.750 ms-per-120-frames across every thread budget, i.e. no win, and is out of scope.
  - swscale spline36-to-spline 4K50, 120 frames: stock / pinned stock / one / two / four / eight threads gave 1089 / 1085 / 1077 / 750 / 750 / 765 ms and 1098 / 1080 / 1078 / 757 / 761 / 753 ms. Two banked threads used 2095 / 2126 ms CPU versus stock's 2218 / 2247 ms. Bank-4 and bank-8 raised CPU above the 1.20× bound. Select two threads on CPUs 4–11.
- [x] [serial] Build the exact Mac-only preset and verify frame hashes. r[onix.britton-mac-pro.downscale]
  - The `zgg61s5q` closure adds only `/etc/mac-pro-downscale.opts`. Existing `/etc`, profile and FFmpeg, kernel, initrd, firmware and boot hook matched generation 106. Targeted `nixfmt` passed.
  - Eight exact rotations gave stock / pinned stock / preset medians of 1104.0 / 1076.3 / 759.9 ms and 1090.5 / 1079.3 / 756.7 ms; median CPU was 2163 → 2086 and 2273 → 2090 ms. Peak RSS was 257.1 and 256.4 MiB, and every framemd5 hash matched stock.
- [x] [serial] Switch through Clan and repeat the installed workload and rollback checks. r[onix.britton-mac-pro.downscale]
  - `onix-deploy --backend clan` activated `48233870299e` as generation 107 in EFI slot 2 without a reboot or new failed units. Generation 106's profile and slot 1 payload, rescue files, management, storage and previous presets matched.
  - Eight live rotations gave stock / pinned stock / preset medians of 1099.4 / 1081.1 / 759.8 ms and 1096.0 / 1077.3 / 759.8 ms; median CPU was 2276 → 2088 and 2254 → 2089 ms. Peak RSS was 257.1 MiB, every framemd5 hash matched stock, and temporary fixtures were removed.
