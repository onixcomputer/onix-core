## AVIF depth option

- [x] [serial] Probe 10-bit lossless AVIF across worker budgets. r[onix.britton-mac-pro.avif]
  - 2160p 16-bit source, three rotations: stock 0.684 s / 2.06 s CPU; banked eight 0.673 / 1.89; banked four 0.741 / 1.81. Sizes were identical (15229797 bytes) and decoded PSNR 83.710 dB. Keep the eight-worker shape.
- [x] [serial] Build the exact launcher and verify both depths and banks. r[onix.britton-mac-pro.avif]
  - The `sghiyzxj` closure changes only the `mac-pro-avif` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 124. Targeted `nixfmt` passed.
  - Three rotations per depth. 8-bit regression: installed vs new 500.3 → 520.7 ms and 1.476 → 1.479 s CPU, byte-identical 9,408,860-byte outputs at 53.029 dB. 10-bit: stock 674.6 ms / 1.99 s CPU; `--depth 10` 645.3 / 1.84; bank 1 652.5 / 1.87; every arm produced the identical 15,229,797-byte file with `Bit Depth: 10` and 83.710 dB. Unknown depths, flags and operand counts exited 64, and temporary fixtures were removed.
- [x] [serial] Switch through Clan and repeat the installed depth and rollback checks. r[onix.britton-mac-pro.avif]
  - `onix-deploy --backend clan` activated `3d12479f1f00` as generation 125 in the second boot slot without a reboot or new failed units. Generation 124's profile and closure, the rescue and management assets, and both slot payloads matched; this link-only change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-avif` is the only changed readback.
  - Three live rotations per depth. 8-bit regression: installed vs new 510.3 → 499.3 ms and 1.485 → 1.470 s CPU, byte-identical 9,408,860-byte outputs at 53.029 dB. 10-bit: stock 693.1 ms / 2.02 s CPU; `--depth 10` 648.8 / 1.86; bank 1 643.3 / 1.86; every arm produced the identical 15,229,797-byte file with `Bit Depth: 10` and 83.710 dB. Unknown depths, flags and operand counts exited 64, and temporary fixtures were removed.
