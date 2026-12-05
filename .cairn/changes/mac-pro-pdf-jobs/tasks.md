## PDF job budget

- [x] [serial] Probe page-render concurrency on 10- and 24-page fixtures. r[onix.britton-mac-pro.pdf-png]
  - 24 pages: 2 jobs 6.8 ms / 13.94 s CPU; 6 jobs 2.3 / 13.71; 8 jobs 1.7 / 13.81.
  - 10 pages: 2 jobs 2.8; 6 jobs 1.1; 8 jobs 1.1. Every arm produced identical page PNGs and total bytes (20750592 / 8646080), RSS stayed near 113 MiB and CPU was flat, so expose 1..8 with default 2 and eight as the ceiling.
- [x] [serial] Build the exact launcher and verify identity, gates and rejections. r[onix.britton-mac-pro.pdf-png]
  - The `yq0mfj79` closure changes only the `mac-pro-pdf-png` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 127. Targeted `nixfmt` was not needed for the shell source, and `bash -n` passed.
  - Two exact rotations on 24 pages (600 DPI): installed 6823.2 ms / 13.76 s CPU, default 6735.6 / 13.69, six jobs 2298.6 / 13.53, eight 1741.4 / 13.58. Page-image fingerprints and total bytes (20750592) matched every arm and both rotations; RSS stayed at 113 MiB. Job counts 0 and 9, a dangling flag, an unknown flag and no arguments exited 64; a missing file exited 66.
- [ ] [serial] Switch through Clan and repeat installed job checks and rollback. r[onix.britton-mac-pro.pdf-png]
