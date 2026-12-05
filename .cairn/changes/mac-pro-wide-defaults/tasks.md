# Tasks

## 1. Ship the measured defaults

- [x] [serial] Flip the three defaults, build, and verify output identity and wall time. r[onix.britton-mac-pro.json-batch] r[onix.britton-mac-pro.bulk-grep] r[onix.britton-mac-pro.manifest-sort]
  - The `i10vdjsg` closure changes only the three launchers; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 174.
  - Three exact default rotations: JSON 0.026 → 0.017 s (0.641×), grep 0.019 → 0.013 s (0.679×, same 24 paths), sort 0.364 → 0.299 s (0.819×); outputs byte-identical.
- [ ] [serial] Deploy generation 175 through Clan and verify live plus rollback.

## Verification

- [x] Exact default pair on all three fixtures: identical outputs and wall at most 0.85x (sort)/0.75x (JSON and grep).
