# Tasks

## 1. Ship the measured worker count

- [x] [serial] Raise the default and range, build, and verify manifest identity and wall time. r[onix.britton-mac-pro.sha256-batch]
  - The `y3w7dq38` closure changes only the batch launcher; other profile entries, kernel, initrd, firmware and boot hook matched generation 164. `bash -n`/ShellCheck passed.
  - Three exact launcher rotations on the 6 GiB sweep: 0.365 → 0.205 s (0.560×), CPU flat at 2.83 s, manifest sha256 854944421885d443… identical at 4736 bytes. A raw xargs screen without launcher overhead gave 0.34× at 32 workers.
- [x] [serial] Deploy generation 165 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `2c3c38e402cc` as generation 165 in the second boot slot without a reboot or new failed units. Generation 164's profile and closure, kernel, initrd, firmware and boot hook matched; the batch launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Two live rotations on the 6 GiB sweep: 0.204 and 0.203 s at 2.84 s CPU (0.557× the pre-deploy 0.366 s), manifest sha256 unchanged.

## Verification

- [x] Exact launcher pair on the 6 GiB sweep: byte-identical manifests, wall at most 0.6x (the launcher adds fixed scratch overhead over the raw 0.34x screen).
