## AV1 Main10 option

- [x] [serial] Measure 10-bit thread and pin budgets and select the mapping. r[onix.britton-mac-pro.av1]
  - 1080p60 48-frame 10-bit: stock 2.903 s / 17.2 s CPU; bank only 1.131 / 5.0; lp=8 pin 1.118 / 5.0; lp=4 pin 1.057 / 4.9.
  - 4K30 12-frame 10-bit: stock 3.1 / 14.6; bank only 1.7 / 5.7; lp=8 1.7 / 5.9; lp=4 1.4 / 5.4. Sizes were identical (1392357/1352913) and source PSNR matched (42.124/41.931 dB), so select one lp=4:pin=1 mapping for both heights.
- [x] [serial] Build the exact launcher and verify both formats and banks. r[onix.britton-mac-pro.av1]
  - The `kfixvxpv` closure changes only the `mac-pro-av1` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 123. Targeted `nixfmt` passed.
  - Three rotations per layout. 8-bit regression: installed vs new 1126.8 → 1111.4 ms and 5.37 → 5.34 s CPU, same 1,757,779 bytes and 41.915 dB. 1080p10: stock 2902.9 ms / 17.3 s CPU; `--main10` 1054.4 / 4.92; bank 1 1029.4 / 4.89; same 1,392,357 bytes and 42.124 dB. 4K10: stock 3070.4 / 14.5; `--main10` 1428.0 / 5.32 (RSS 2984 vs 4679 MiB); bank 1 1412.1 / 5.30; same 1,352,913 bytes and 41.931 dB. Unknown flags, banks and operand counts exited 64.
- [x] [serial] Switch through Clan and repeat the installed format checks and rollback. r[onix.britton-mac-pro.av1]
  - `onix-deploy --backend clan` activated `35b3b71a6bb1` as generation 124 in the second boot slot without a reboot or new failed units. Generation 123's profile and closure, the rescue and management assets, and both slot payloads matched; this link-only change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-av1` is the only changed readback.
  - Three live rotations per layout. 8-bit regression: installed vs new 1108.1 → 1112.5 ms and 5.29 → 5.30 s CPU, same 1,757,779 bytes and 41.915 dB. 1080p10: stock 2976.9 ms / 17.3 s CPU; `--main10` 1032.6 / 4.86; bank 1 1049.6 / 4.98; same 1,392,357 bytes and 42.124 dB. 4K10: stock 3147.4 / 14.8; `--main10` 1423.8 / 5.32 (RSS 3010 vs 4713 MiB); bank 1 1471.2 / 5.47; same 1,352,913 bytes and 41.931 dB. Unknown flags, banks and operand counts exited 64, and temporary fixtures were removed.
