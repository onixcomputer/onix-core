# Tasks

## 1. Ship the measured wide mode

- [x] [serial] Add `--bank wide`, build, and verify matched sets and wall time. r[onix.britton-mac-pro.bulk-grep]
  - The `xmwxq3i7` closure changes only the search launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 166. `bash -n`/ShellCheck passed.
  - Five exact rotations on the 3 GiB sweep: 147.3 → 61.7 ms (0.42×), CPU 0.40-0.46 → 0.78 s, the same 24-path set in every arm.
- [x] [serial] Deploy generation 167 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `58e5e04e18fa` as generation 167 in the second boot slot without a reboot or new failed units. Generation 166's profile and closure, kernel, initrd, firmware and boot hook matched; the search launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Two live rotations: banked 0.145/0.144 s against wide 0.064/0.062 s (0.44× and 0.43×), the same 24-path matched set.

## Verification

- [x] Exact launcher pair on the 3 GiB sweep: identical sorted matched sets, wall at most 0.5x.
