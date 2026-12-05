# Tasks

## 1. Ship the wide pack

- [x] [serial] Add `wide`, build, and verify archive identity and wall time. r[onix.britton-mac-pro.jpeg-xl]
  - The `5x4p73y1` closure changes only the JPEG XL launcher; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 173.
  - Five exact launcher rotations on the 96 MP JPEG: 0.570 → 0.535 s (0.939×); CPU 1.03 → 1.10 s; archive sha256 451eb7fcd315028d… identical at 4,373,727 bytes.
- [ ] [serial] Deploy generation 174 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair on the 96 MP JPEG: byte-identical archive and wall at most 0.97x.
