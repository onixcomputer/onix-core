## Mac Pro OpenBLAS banks

- [x] [serial] Compare isolated performance-core banks with both existing placement baselines. r[onix.britton-mac-pro.openblas-banks]
  - Four pairs per arm verified eight P-cores per bank, numerical parity and qualified timings. For FP32 512, FP32 1024, FP64 512 and FP64 1024 respectively, paired medians were 137.942 → 70.815, 237.451 → 137.266, 229.565 → 110.093, and 439.797 → 241.549 ms versus the sixteen-thread launcher. Bank mode also reduced the sum of median pair CPU times by 14.1% versus unpinned eight-thread jobs.
- [x] [serial] Build the exact Mac-only generation and stage the launcher contract and workload. r[onix.britton-mac-pro.openblas-banks]
  - The `zmhc2d3g1bgz4a50qg24g4sja1m3xhgk` closure changes only `mac-pro-openblas-run` among profile commands. Kernel, initrd, firmware, EFI hook, mounts, Nix settings, resource slices, and management inputs matched generation 39. `nixfmt` and the shell build checks passed.
  - The staged launcher rejected invalid and incomplete selectors and preserved unprivileged execution, arguments, and exit status. The ordinary mode still used 16 threads and kept the caller's mask. The exact eight-thread bank mode reproduced both masks and every matrix digest. All four shapes passed timing and CPU gates, including 13.7% lower aggregate paired CPU time than unpinned eight-thread jobs.
- [ ] [serial] Switch through Clan from main and verify the installed mode and rollback slot. r[onix.britton-mac-pro.openblas-banks]
