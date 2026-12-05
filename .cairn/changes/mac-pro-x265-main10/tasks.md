## Mac Pro Main10 x265 option

- [x] [serial] Measure 10-bit thread budgets and select the branch mapping. r[onix.britton-mac-pro.x265]
  - 1080p60 96-frame 10-bit: stock 2506.8 ms / 23.7 s CPU; pinned default 2520.4 / 23.3; `pools=8:frame-threads=4` 1310.5 / 9.9; eight frame threads 1625.8 / 16.2. Sizes 1593911–1593912 bytes and source PSNR 38.232 for both compared arms.
  - 4K30 24-frame 10-bit: stock 1817.3 ms / 15.8 s; `pools=8:frame-threads=4` 1620.2 / 10.5; eight frame threads 1293.3 / 13.3. The existing height switch therefore applies to 10-bit too: pool params below 2160 lines, eight frame threads above. Select `--main10` with the same switch.
- [x] [serial] Build the exact launcher and verify both formats and banks. r[onix.britton-mac-pro.x265]
  - The `w7zgncdz` closure changes only the `mac-pro-x265` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 122. Targeted `nixfmt` passed.
  - Three exact rotations per layout. 8-bit regression: installed vs new 805.2 → 870.2 ms and 5.31 → 5.59 s CPU, same size and 38.232 dB. 1080p10: stock 2590.4 ms / 24.2 s CPU; `--main10` 1324.4 / 9.73; bank 1 1267.0 / 9.56; size differs by one byte and PSNR 38.232 both ways. 4K10: stock 1839.1 / 16.2; `--main10` 1380.3 / 13.8 (RSS 2702 vs 2365 MiB); bank 1 1316.9 / 13.3; PSNR 40.340 both ways. Unknown flags and banks exited 64.
- [ ] [serial] Switch through Clan and repeat the installed format checks and rollback. r[onix.britton-mac-pro.x265]
