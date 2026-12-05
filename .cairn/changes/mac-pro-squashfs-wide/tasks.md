# Tasks

## 1. Ship the measured width

- [x] [serial] Widen the default and pin, build, and verify tree identity and wall time. r[onix.britton-mac-pro.squashfs-restore]
  - The `6mhz2ib4` closure changes only the restore launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 160. `bash -n`/ShellCheck passed.
  - Three exact rotations on the 381 MiB Mesa+FFmpeg xz image: 402.6 → 252.1 ms (0.626×); CPU 2.90 → 2.97 s; peak RSS 74544 → 74496 KiB; root-relative tree digest ec47e81d29c77b5a… identical.
- [x] [serial] Deploy generation 161 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `295225be946e` as generation 161 in the first boot slot without a reboot or new failed units. Generation 160's profile and closure, kernel, initrd, firmware and boot hook matched; the restore launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Three live rotations after activation: 256.9 ms against the pre-deploy eight-processor 402.6 ms (0.638×), tree digest ec47e81d29c77b5a… identical and peak RSS 73728 KiB.

## Verification

- [x] Exact pair on the xz image: root-relative tree digests identical, wall at most 0.80x.
