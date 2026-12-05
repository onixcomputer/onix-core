# Tasks

## 1. Ship the measured worker count

- [x] [serial] Raise the default and range, build, and verify manifest identity and wall time. r[onix.britton-mac-pro.sha256-batch]
  - The `y3w7dq38` closure changes only the batch launcher; other profile entries, kernel, initrd, firmware and boot hook matched generation 164. `bash -n`/ShellCheck passed.
  - Three exact launcher rotations on the 6 GiB sweep: 0.365 → 0.205 s (0.560×), CPU flat at 2.83 s, manifest sha256 854944421885d443… identical at 4736 bytes. A raw xargs screen without launcher overhead gave 0.34× at 32 workers.
- [ ] [serial] Deploy generation 165 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair on the 6 GiB sweep: byte-identical manifests, wall at most 0.6x (the launcher adds fixed scratch overhead over the raw 0.34x screen).
