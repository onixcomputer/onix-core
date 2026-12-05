# Tasks

## 1. Ship the measured wide mode

- [x] [serial] Add `--bank wide`, build, and verify decoded identity, size and wall time. r[onix.britton-mac-pro.av1]
  - The `870wih5x` closure changes only the AV1 launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 163. `bash -n`/ShellCheck passed.
  - Five exact rotations: 1080p 1540 → 1327 ms (0.862×), RSS 1356 → 2169 MiB; 4K 2414 → 2074 ms (0.859×), RSS 3.44 → 6.06 GiB. Sizes identical and decoded framemd5 identical on both fixtures. A 4 GiB proof cgroup OOM-killed the 4K wide arm, so the qualification ran at 8 GiB.
- [x] [serial] Deploy generation 164 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `fd9b6ecd3e5d` as generation 164 in the first boot slot without a reboot or new failed units. Generation 163's profile and closure, kernel, initrd, firmware and boot hook matched; the AV1 launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Two live rotations per fixture: 1080p 1522 → 1331 ms (0.875×) and 4K 2429 → 2072 ms (0.853×), identical sizes and framemd5.

## Verification

- [x] Exact launcher pair on the 1080p and 4K fixtures: framemd5 equal, size identical, wall at most 0.95x.
