## Mac Pro tiled lossless AVIF

- [x] [serial] Measure single-image lossless encoding across the physical CPU worker budgets. r[onix.britton-mac-pro.tiled-avif]
  - Two screened medians with 1 / 4 / 8 jobs were 2.354 / 0.845 / 0.708 s for 2160p and 1.061 / 0.404 / 0.364 s for 1440p. Both decoders recovered every RGBA byte. Four passed all gates; eight missed the CPU budget at 1440p.
- [x] [serial] Build and qualify the exact native encoder and four-worker option file. r[onix.britton-mac-pro.tiled-avif]
  - Four exact runs gave 1 / 4 / 8 job medians of 2.344 / 0.832 / 0.723 s at 2160p and 1.052 / 0.409 / 0.377 s at 1440p. Four-job CPU time was 2.490 and 1.197 s (6.5% and 14.1% more than one job); peak RSS was 298.66 and 132.36 MiB. Both files were slightly smaller than the one-job outputs. Both decoders recovered the exact RGBA samples, and the existing-destination guard passed.
  - The `ga1f6cy7` toplevel adds only `/etc/mac-pro-avifenc` and `/etc/mac-pro-avif-lossless.opts`. The encoder matches the signed libavif 1.4.2 executable and the option file matches byte-for-byte. Kernel, initrd, boot hook, firmware, profile commands and previous entries match generation 77. Targeted formatting passed.
- [x] [serial] Activate through Clan and verify installed encodes and retained rollback. r[onix.britton-mac-pro.tiled-avif]
  - `onix-deploy --backend clan` activated `cf12890c7343` as generation 78 in EFI slot 1, without a reboot or new failed units. Generation 77 and its slot 2 payload remain intact. Rescue files, management, storage policy and existing media utilities matched the baseline.
  - Four installed runs gave 1 / 4 / 8 job medians of 2.343 / 0.841 / 0.694 s at 2160p and 1.052 / 0.417 / 0.371 s at 1440p. Four-job CPU medians of 2.492 and 1.223 s and peak RSS of 303.30 and 130.86 MiB passed the bounds. Both decoders reproduced every RGBA byte, including hidden RGB. Output digests matched staging; the overwrite guard passed and temporary fixtures were removed.
