## Mac Pro parallel bzip2 restore

- [x] [serial] Compare native worker counts on a physical Mac Pro with ordinary and concatenated streams. r[onix.britton-mac-pro.parallel-bzip2]
  - Four rotated runs on a 92,641,280-byte tar gave stock → two-worker medians of 1,663.973 → 610.623 ms for the ordinary stream and 1,653.719 → 608.908 ms for the concatenated stream. Median CPU fell 21.8% and 24.0%, and every complete digest matched. Four workers also passed at 319.113 and 320.914 ms; two were the smallest passing budget. CRC, truncation, odd paths, and stdin passed.
  - The separate NVMe screens kept their defaults: idle I/O priority cut concurrent write bandwidth from 3.01 to 0.24 GB/s, and reducing direct writes to 16 or 4 MiB did not improve the foreground p99. FFV1 slice and queue changes did not meet the peak-memory gate for 4K video. None of these variants ships here.
- [x] [serial] Build and verify the exact Mac-only profile and repeat the archive contract. r[onix.britton-mac-pro.parallel-bzip2]
  - The `x7cwp8by` closure adds `lbzip2`, `lbunzip2`, and `lbzcat` from the locked AArch64 package. Stock bzip2, existing profile entries, media presets, kernel, initrd, EFI hook, mounts, resource controls and management inputs matched generation 57. Targeted `nixfmt` and the system build passed.
  - Exact-decoder medians were 1,666.482 → 604.838 ms and 1,660.633 → 617.792 ms for the ordinary and concatenated layouts. Peak measured RSS stayed below 50 MiB. All independent digests, CRC and truncation failure, source preservation and stdin checks passed.
- [ ] [serial] Activate through Clan from main and verify installed restore behavior, management and rollback. r[onix.britton-mac-pro.parallel-bzip2]
