## SHA-256 job budget

- [x] [serial] Probe worker budgets on equal and uneven RAM-resident sets. r[onix.britton-mac-pro.sha256-batch]
  - Equal 1,024 × 1 MiB: 4 jobs 1.0 ms / 3.75 s CPU; 6 0.7 / 3.53; 8 0.4 / 2.92.
  - Uneven 512-file 1 GiB set: 4 0.7 / 2.42; 6 0.4 / 2.32; 8 0.3 / 1.93. Manifests matched exactly, RSS stayed near 4 MiB, and eight used less aggregate CPU, so expose 1..8 with default 4.
- [x] [serial] Build the exact launcher and verify manifests, gates and rejections. r[onix.britton-mac-pro.sha256-batch]
  - The `f24hkppsz4na` launcher changes only the `mac-pro-sha256sum` profile link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 128. Targeted `nixfmt` passed.
  - Two exact rotations per layout. Equal 512 × 1 MiB: installed 454.9 ms / 1.60 s CPU, default 469.6 / 1.68, eight jobs 205.7 / 1.28. Uneven 256 files: installed 267.6 / 0.95, default 275.6 / 0.98, eight 118.4 / 0.72. Manifests matched every arm, RSS stayed near 4 MiB, `--` with a leading-dash name matched stock, invalid counts and operands exited 64, and a missing file exited 66.
- [ ] [serial] Switch through Clan and repeat installed job checks and rollback. r[onix.britton-mac-pro.sha256-batch]
