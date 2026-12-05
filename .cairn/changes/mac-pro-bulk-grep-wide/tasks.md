# Tasks

## 1. Ship the measured wide mode

- [x] [serial] Add `--bank wide`, build, and verify matched sets and wall time. r[onix.britton-mac-pro.bulk-grep]
  - The `xmwxq3i7` closure changes only the search launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 166. `bash -n`/ShellCheck passed.
  - Five exact rotations on the 3 GiB sweep: 147.3 → 61.7 ms (0.42×), CPU 0.40-0.46 → 0.78 s, the same 24-path set in every arm.
- [ ] [serial] Deploy generation 167 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair on the 3 GiB sweep: identical sorted matched sets, wall at most 0.5x.
