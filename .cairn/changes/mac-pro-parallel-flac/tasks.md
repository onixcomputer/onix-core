## Mac Pro parallel FLAC encoding

- [x] [serial] Screen native worker counts on the physical M2 Ultra with verified audio. r[onix.britton-mac-pro.parallel-flac]
  - Four rotated runs measured one → two workers at 1,002.950 → 515.503 ms for 24-bit/96 kHz stereo and 787.995 → 414.058 ms for 16-bit/48 kHz 5.1. Output sizes and decoded PCM matched; CPU was 1.026× and 1.048× the control. Four workers also qualified at 286.357 and 299.750 ms, but two were the smallest passing budget.
  - No queue or OpenBLAS tuning ships with this change. An incomplete buffered-writeback pilot found no foreground p99 gain at 750 µs and restored 2,000 µs. Four-cluster OpenBLAS placements missed the aggregate CPU-time gate.
- [x] [serial] Build the exact Mac-only generation and verify the commands, output contract and existing boot inputs. r[onix.britton-mac-pro.parallel-flac]
  - The `pvjj8y0k` closure adds only the pinned AArch64 `flac` and `metaflac` commands. Remaining profile links, kernel, initrd, firmware, EFI hook, media presets, mounts, resource controls and management inputs matched generation 56. Targeted `nixfmt` and the system build passed.
  - Four rotated runs with the exact binaries measured 996.873 → 508.589 ms for stereo and 779.423 → 413.916 ms for 5.1. Peak RSS was 20.6 MiB; compressed sizes, independently decoded PCM, and headers matched the control. Refusing to replace an existing archive passed.
- [x] [serial] Switch through Clan from main; repeat the installed workload and verify rollback and management. r[onix.britton-mac-pro.parallel-flac]
  - `onix-deploy --backend clan` activated generation 57 from `4c6036f0` in EFI slot 2. Canonical Cairn validation and all three gates passed. Generation 56's profile and slot 1 payload, both EFI payload timestamps, rescue files, boot ID, pinned management, and storage health were unchanged. No new units failed.
  - Four live pairs gave 998.357 → 521.925 ms for stereo and 788.768 → 417.946 ms for 5.1. Encoder CPU rose 4.4% and 5.6%, with peak RSS at 21.3 MiB. Compressed sizes, decoded PCM, and stream headers matched for every encode. The existing-output guard passed and the transient proof and fixtures were removed.
