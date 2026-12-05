# Tasks

## 1. Ship the measured defaults

- [x] [serial] Flip the three defaults, build, and verify output identity and wall time. r[onix.britton-mac-pro.json-batch] r[onix.britton-mac-pro.bulk-grep] r[onix.britton-mac-pro.manifest-sort]
  - The `i10vdjsg` closure changes only the three launchers; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 174.
  - Three exact default rotations: JSON 0.026 → 0.017 s (0.641×), grep 0.019 → 0.013 s (0.679×, same 24 paths), sort 0.364 → 0.299 s (0.819×); outputs byte-identical.
- [x] [serial] Deploy generation 175 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `bbe778413cab` as generation 175 in the second boot slot without a reboot or new failed units. Generation 174's profile and closure, kernel, initrd, firmware and boot hook matched; the three launcher links are the only changed readbacks.
  - The deploy ran from a shared clone at the change contract commit on top of the mantle-fleet commits; its toplevel matched the qualified closure. Two live default rotations: JSON 0.016/0.017 s, grep 0.012/0.013 s, sort 0.295/0.304 s, all with the staging outputs.

## Verification

- [x] Exact default pair on all three fixtures: identical outputs and wall at most 0.85x (sort)/0.75x (JSON and grep).
