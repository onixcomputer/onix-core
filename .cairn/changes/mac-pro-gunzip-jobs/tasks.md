## Gunzip job budget

- [x] [serial] Probe rapidgzip worker budgets on a 768 MiB archive. r[onix.britton-mac-pro.parallel-gzip-restore]
  - 2 jobs 0.2 ms / 0.36 s CPU / 53 MiB; 4 0.1 / 0.40 / 86; 6 0.1 / 0.42 / 130; 8 0.1 / 0.46 / 149. Every arm and rotation reproduced the source digest, so expose 1..8 with default 4 and eight as the ceiling.
- [x] [serial] Build the exact launcher and verify digest, gates and rejections. r[onix.britton-mac-pro.parallel-gzip-restore]
  - The `pz762wb6` launcher changes only the profile `mac-pro-gunzip-parallel` link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 129. Targeted `nixfmt` passed.
  - Two exact rotations on 512 MiB: installed 109.1 ms / 0.31 s CPU / 90 MiB, default 106.9 / 0.28 / 101, eight jobs 72.8 / 0.33 / 129. Every arm reproduced the source digest, `--` with a leading-dash name restored correctly, invalid counts and operands exited 64, and a missing file exited 66.
- [ ] [serial] Switch through Clan and repeat installed job checks and rollback. r[onix.britton-mac-pro.parallel-gzip-restore]
