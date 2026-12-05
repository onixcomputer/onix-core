## 1440p height split

- [x] [serial] Probe the switch boundary at 1440p in both formats. r[onix.britton-mac-pro.x265]
  - 8-bit, 96 frames: stock 2.5 ms / 25.6 s CPU; pool 1.6 / 12.5; eight threads 1.3 / 15.9.
  - 10-bit: stock 2.6 / 27.8; pool 1.9 / 14.9; eight threads 1.5 / 18.8. Sizes matched within one byte and PSNR matched exactly, so move the split to 1440 lines.
- [x] [serial] Build the exact launcher and verify the mid-height band plus 1080p and 4K regressions. r[onix.britton-mac-pro.x265]
  - The `4974kq91` closure changes only the `mac-pro-x265` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 126. Targeted `nixfmt` passed.
  - Three exact rotations. 1080p8 installed → new 856.5 → 818.2 ms, 1080p10 736.2 → 770.4, 4K8 1275.9 → 1245.0; sizes and PSNR matched exactly (matroska segment UIDs differ by mux). 1440p8 previous pool 1625.9 ms / 12.49 s CPU vs split 1346.0 / 16.01 (0.828× wall, 0.835× worst, one byte larger, PSNR 38.216). 1440p10 pool 1908.1 / 14.82 vs split 1466.9 / 18.56 (0.769×, 0.770×, one byte larger, PSNR 38.236).
- [ ] [serial] Switch through Clan and repeat the installed height checks and rollback. r[onix.britton-mac-pro.x265]
