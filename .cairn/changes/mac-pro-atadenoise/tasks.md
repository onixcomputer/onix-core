## Mac Pro banked atadenoise

- [x] [serial] Compare denoisers and thread budgets and select the bounded preset. r[onix.britton-mac-pro.atadenoise]
  - A quick probe also measured hqdn3d (four banked threads, 1.6× faster) and atadenoise. atadenoise had the stronger signal and CPU did not rise, so it is the candidate; hqdn3d stays out of scope.
  - Six rotated trials: stock / pinned stock / four / eight threads gave 1611 / 1597 / 450 / 417 ms at 1080p60 and 2696 / 2680 / 739 / 649 ms at 4K30. Median CPU was 2384 → 2016 ms (four threads) and 3623 → 3291 ms, with peak RSS at 132 and 340 MiB. Bank-4 and bank-8 both passed; four is the smallest passing budget and uses less CPU, so select four on CPUs 4–11.
- [x] [serial] Build the exact Mac-only preset and verify frame hashes. r[onix.britton-mac-pro.atadenoise]
  - The `99vfmdvx` closure adds only `/etc/mac-pro-atadenoise.opts`. Existing `/etc`, profile and FFmpeg, kernel, initrd, firmware and boot hook matched generation 107. Targeted `nixfmt` passed.
  - Eight exact rotations gave stock / pinned stock / preset medians of 1603.2 / 1596.2 / 467.3 ms at 1080p60 and 2704.4 / 2684.6 / 747.8 ms at 4K30; median CPU was 2567 → 2082 and 3551 → 3301 ms. Peak RSS was 120.0 and 340.6 MiB, and every framemd5 hash matched stock.
- [ ] [serial] Switch through Clan and repeat the installed workload and rollback checks. r[onix.britton-mac-pro.atadenoise]
