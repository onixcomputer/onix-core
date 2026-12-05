# Tasks

## 1. Ship the measured width

- [x] [serial] Widen the default and pin, build, and verify tree identity and wall time. r[onix.britton-mac-pro.squashfs-restore]
  - The `6mhz2ib4` closure changes only the restore launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 160. `bash -n`/ShellCheck passed.
  - Three exact rotations on the 381 MiB Mesa+FFmpeg xz image: 402.6 → 252.1 ms (0.626×); CPU 2.90 → 2.97 s; peak RSS 74544 → 74496 KiB; root-relative tree digest ec47e81d29c77b5a… identical.
- [ ] [serial] Deploy generation 161 through Clan and verify live plus rollback.

## Verification

- [x] Exact pair on the xz image: root-relative tree digests identical, wall at most 0.80x.
