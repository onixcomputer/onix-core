# Tasks

## 1. Ship the wide mode

- [x] [serial] Add `--bank wide`, build, and verify byte identity and wall time. r[onix.britton-mac-pro.avif]
  - The `jm7h25zy` closure changes only the AVIF launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 172. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations: 8-bit 0.592 → 0.579 s (0.979×), 10-bit 0.720 → 0.700 s (0.972×); AVIF bytes and sizes identical in every rotation; CPU flat.
- [x] [serial] Deploy generation 173 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `8e186d095ed2` as generation 173 in the second boot slot without a reboot or new failed units. Generation 172's profile and closure, kernel, initrd, firmware and boot hook matched; the AVIF launcher is the only changed readback.
  - The deploy ran from a shared clone at the change contract commit; its toplevel matched the qualified closure. Two live wide rotations: 0.579/0.579 s at 8-bit and 0.702/0.703 s at 10-bit, with the same AVIF sha256 as the banked preset.

## Verification

- [x] Exact launcher pair on both 4K fixtures: byte-identical AVIFs and wall at most 0.99x.
