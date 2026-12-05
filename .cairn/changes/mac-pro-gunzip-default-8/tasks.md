# Tasks

## 1. Ship the measured default

- [x] [serial] Change the default, build, and verify byte identity and wall time. r[onix.britton-mac-pro.parallel-gzip-restore]
  - The `bx3zdajp` closure changes only the launcher link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 159. `bash -n` and the ShellCheck build passed.
  - Five exact rotations on a 512 MiB text archive: 280.6 → 208.8 ms (0.744×); CPU 0.950 → 0.990 s; peak RSS 412896 → 1024816 KiB; every rotation reproduced the source SHA-256.
- [ ] [serial] Deploy generation 160 through Clan and verify live plus rollback.

## Verification

- [ ] Exact pair of the installed and staged launchers over a 512 MiB archive: identical SHA-256 and wall at most 0.85x.
