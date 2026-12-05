# Tasks

## 1. Ship the wide pack

- [x] [serial] Add `wide`, build, and verify archive identity and wall time. r[onix.britton-mac-pro.jpeg-xl]
  - The `5x4p73y1` closure changes only the JPEG XL launcher; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 173.
  - Five exact launcher rotations on the 96 MP JPEG: 0.570 → 0.535 s (0.939×); CPU 1.03 → 1.10 s; archive sha256 451eb7fcd315028d… identical at 4,373,727 bytes.
- [x] [serial] Deploy generation 174 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `27e95c740f3f` as generation 174 in the first boot slot without a reboot or new failed units. Generation 173's profile and closure, kernel, initrd, firmware and boot hook matched; the JPEG XL launcher is the only changed readback.
  - The deploy ran from a shared clone at the change contract commit; its toplevel matched the qualified closure. Two live wide rotations: 0.540 and 0.534 s against the pre-deploy 0.570 s, archive sha256 unchanged.

## Verification

- [x] Exact launcher pair on the 96 MP JPEG: byte-identical archive and wall at most 0.97x.
