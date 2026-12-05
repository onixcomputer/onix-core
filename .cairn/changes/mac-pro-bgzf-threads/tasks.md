# Tasks

## 1. Ship the measured worker count

- [x] [serial] Change the preset, build, and verify archive identity and wall time. r[onix.britton-mac-pro.bgzf-streams]
  - The `x7hxw7da` closure changes only the pack preset; the binary, profile, kernel, initrd, firmware and boot hook matched generation 167.
  - Three exact launcher rotations on the 1 GiB fixture: 0.829 → 0.500 s (0.604×); CPU 2.9 → 5.5 s; archive sha256 ae8ce85469a27fdd… identical at 106,180,207 bytes.
- [x] [serial] Deploy generation 168 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `6262bab03d7b` as generation 168 in the first boot slot without a reboot or new failed units. Generation 167's profile and closure, kernel, initrd, firmware, boot hook and the bgzip binary matched; the pack preset is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Two live rotations: 0.528 and 0.443 s against the pre-deploy 0.832 s, archive sha256 ae8ce85469a27fdd… unchanged.

## Verification

- [x] Exact pair on the 1 GiB fixture: byte-identical archive, wall at most 0.7x.
