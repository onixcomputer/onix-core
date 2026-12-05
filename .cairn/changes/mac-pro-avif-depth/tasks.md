## AVIF depth option

- [x] [serial] Probe 10-bit lossless AVIF across worker budgets. r[onix.britton-mac-pro.avif]
  - 2160p 16-bit source, three rotations: stock 0.684 s / 2.06 s CPU; banked eight 0.673 / 1.89; banked four 0.741 / 1.81. Sizes were identical (15229797 bytes) and decoded PSNR 83.710 dB. Keep the eight-worker shape.
- [x] [serial] Build the exact launcher and verify both depths and banks. r[onix.britton-mac-pro.avif]
  - The `sghiyzxj` closure changes only the `mac-pro-avif` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 124. Targeted `nixfmt` passed.
  - Three rotations per depth. 8-bit regression: installed vs new 500.3 → 520.7 ms and 1.476 → 1.479 s CPU, byte-identical 9,408,860-byte outputs at 53.029 dB. 10-bit: stock 674.6 ms / 1.99 s CPU; `--depth 10` 645.3 / 1.84; bank 1 652.5 / 1.87; every arm produced the identical 15,229,797-byte file with `Bit Depth: 10` and 83.710 dB. Unknown depths, flags and operand counts exited 64, and temporary fixtures were removed.
- [ ] [serial] Switch through Clan and repeat the installed depth and rollback checks. r[onix.britton-mac-pro.avif]
