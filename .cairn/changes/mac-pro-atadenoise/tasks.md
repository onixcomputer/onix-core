## Mac Pro banked atadenoise

- [x] [serial] Compare denoisers and thread budgets and select the bounded preset. r[onix.britton-mac-pro.atadenoise]
  - A quick probe also measured hqdn3d (four banked threads, 1.6× faster) and atadenoise. atadenoise had the stronger signal and CPU did not rise, so it is the candidate; hqdn3d stays out of scope.
  - Six rotated trials: stock / pinned stock / four / eight threads gave 1611 / 1597 / 450 / 417 ms at 1080p60 and 2696 / 2680 / 739 / 649 ms at 4K30. Median CPU was 2384 → 2016 ms (four threads) and 3623 → 3291 ms, with peak RSS at 132 and 340 MiB. Bank-4 and bank-8 both passed; four is the smallest passing budget and uses less CPU, so select four on CPUs 4–11.
- [x] [serial] Build the exact Mac-only preset and verify frame hashes. r[onix.britton-mac-pro.atadenoise]
  - The `99vfmdvx` closure adds only `/etc/mac-pro-atadenoise.opts`. Existing `/etc`, profile and FFmpeg, kernel, initrd, firmware and boot hook matched generation 107. Targeted `nixfmt` passed.
  - Eight exact rotations gave stock / pinned stock / preset medians of 1603.2 / 1596.2 / 467.3 ms at 1080p60 and 2704.4 / 2684.6 / 747.8 ms at 4K30; median CPU was 2567 → 2082 and 3551 → 3301 ms. Peak RSS was 120.0 and 340.6 MiB, and every framemd5 hash matched stock.
- [x] [serial] Switch through Clan and repeat the installed workload and rollback checks. r[onix.britton-mac-pro.atadenoise]
  - `onix-deploy --backend clan` activated `55f4b9a48b92` as generation 108 in EFI slot 1 without a reboot or new failed units. Generation 107's profile and slot 2 payload, rescue files, management, storage and previous presets matched.
  - Eight live rotations gave stock / pinned stock / preset medians of 1607.1 / 1593.3 / 464.2 ms and 2696.3 / 2676.8 / 741.8 ms; median CPU was 2094 → 2056 and 3636 → 3298 ms. Peak RSS was 120.3 and 351.8 MiB, every framemd5 hash matched stock, and temporary fixtures were removed.
