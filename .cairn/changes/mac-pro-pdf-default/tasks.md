## PDF default pool

- [x] [serial] Confirm the eight-page cost from the generation-128 probe. r[onix.britton-mac-pro.pdf-png]
  - 24 pages: pair 6823.2 ms / 13.76 s CPU / 113 MiB; six 2298.6 / 13.53 / 113; eight 1741.4 / 13.58 / 113. Identical page sets and bytes, flat CPU and RSS, so promote eight to the default.
- [x] [serial] Build the exact launcher and verify identity, gates and rejections. r[onix.britton-mac-pro.pdf-png]
  - The `m6xq3wsd` closure changes only the `mac-pro-pdf-png` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 131.
  - Two exact rotations on 24 pages: installed pair 6763.2 ms / 13.74 s CPU / 113 MiB, new default 1784.8 / 13.66 / 113, `--jobs 2` 6808.2 / 13.83 / 113, `--jobs 8` 1747.5. Page fingerprints and total bytes (20750592) matched every arm, and rejection codes matched the previous launch.
- [ ] [serial] Switch through Clan and repeat installed defaults and rollback. r[onix.britton-mac-pro.pdf-png]
