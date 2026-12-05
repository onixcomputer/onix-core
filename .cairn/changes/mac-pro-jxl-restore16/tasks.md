# Tasks

## 1. Ship the approved trade

- [x] [serial] Change restore threads, build, and verify output bytes and wall time. r[onix.britton-mac-pro.jpeg-xl]
  - The `cnb3gy8h` closure changes only the JPEG XL launcher; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 171. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations on a 96 MP archive: 0.507 → 0.479 s (0.943×); CPU 0.918 → 0.952 s; every reconstructed JPEG matched the source SHA-256.
- [x] [serial] Deploy generation 172 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `9fb6368d1ceb` as generation 172 in the first boot slot without a reboot or new failed units. Generation 171's profile and closure, kernel, initrd, firmware and boot hook matched; the JPEG XL launcher is the only changed readback.
  - The deploy ran from a shared clone at the change contract commit on top of the mantle-fleet commits; its toplevel matched the qualified closure. Two live rotations: 0.478 and 0.477 s against the pre-deploy 0.507 s, every output byte-identical.

## Verification

- [x] Exact launcher pair on the 96 MP archive: byte-identical reconstructed JPEG and wall at most 0.97x.
