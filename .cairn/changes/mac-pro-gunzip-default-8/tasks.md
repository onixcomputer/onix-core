# Tasks

## 1. Ship the measured default

- [x] [serial] Change the default, build, and verify byte identity and wall time. r[onix.britton-mac-pro.parallel-gzip-restore]
  - The `bx3zdajp` closure changes only the launcher link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 159. `bash -n` and the ShellCheck build passed.
  - Five exact rotations on a 512 MiB text archive: 280.6 → 208.8 ms (0.744×); CPU 0.950 → 0.990 s; peak RSS 412896 → 1024816 KiB; every rotation reproduced the source SHA-256.
- [x] [serial] Deploy generation 160 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `657d4518d8e1` as generation 160 in the first boot slot without a reboot or new failed units. Generation 159's profile and closure, kernel, initrd, firmware and boot hook matched; the gzip launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Three live rotations after activation: 206.1 ms against the pre-deploy four-worker 280.6 ms (0.734×), every rotation reproducing the source SHA-256.

## Verification

- [ ] Exact pair of the installed and staged launchers over a 512 MiB archive: identical SHA-256 and wall at most 0.85x.
