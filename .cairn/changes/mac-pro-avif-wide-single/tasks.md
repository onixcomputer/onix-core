# Tasks

## 1. Ship the wide mode

- [x] [serial] Add `--bank wide`, build, and verify byte identity and wall time. r[onix.britton-mac-pro.avif]
  - The `jm7h25zy` closure changes only the AVIF launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 172. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations: 8-bit 0.592 → 0.579 s (0.979×), 10-bit 0.720 → 0.700 s (0.972×); AVIF bytes and sizes identical in every rotation; CPU flat.
- [ ] [serial] Deploy generation 173 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair on both 4K fixtures: byte-identical AVIFs and wall at most 0.99x.
