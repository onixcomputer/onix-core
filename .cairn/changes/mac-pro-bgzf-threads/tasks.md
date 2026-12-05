# Tasks

## 1. Ship the measured worker count

- [x] [serial] Change the preset, build, and verify archive identity and wall time. r[onix.britton-mac-pro.bgzf-streams]
  - The `x7hxw7da` closure changes only the pack preset; the binary, profile, kernel, initrd, firmware and boot hook matched generation 167.
  - Three exact launcher rotations on the 1 GiB fixture: 0.829 → 0.500 s (0.604×); CPU 2.9 → 5.5 s; archive sha256 ae8ce85469a27fdd… identical at 106,180,207 bytes.
- [ ] [serial] Deploy generation 168 through Clan and verify live plus rollback.

## Verification

- [x] Exact pair on the 1 GiB fixture: byte-identical archive, wall at most 0.7x.
