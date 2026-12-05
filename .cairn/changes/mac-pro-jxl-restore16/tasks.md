# Tasks

## 1. Ship the approved trade

- [x] [serial] Change restore threads, build, and verify output bytes and wall time. r[onix.britton-mac-pro.jpeg-xl]
  - The `cnb3gy8h` closure changes only the JPEG XL launcher; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 171. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations on a 96 MP archive: 0.507 → 0.479 s (0.943×); CPU 0.918 → 0.952 s; every reconstructed JPEG matched the source SHA-256.
- [ ] [serial] Deploy generation 172 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair on the 96 MP archive: byte-identical reconstructed JPEG and wall at most 0.97x.
