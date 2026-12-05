## PDF default pool

- [x] [serial] Confirm the eight-page cost from the generation-128 probe. r[onix.britton-mac-pro.pdf-png]
  - 24 pages: pair 6823.2 ms / 13.76 s CPU / 113 MiB; six 2298.6 / 13.53 / 113; eight 1741.4 / 13.58 / 113. Identical page sets and bytes, flat CPU and RSS, so promote eight to the default.
- [x] [serial] Build the exact launcher and verify identity, gates and rejections. r[onix.britton-mac-pro.pdf-png]
  - The `m6xq3wsd` closure changes only the `mac-pro-pdf-png` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 131.
  - Two exact rotations on 24 pages: installed pair 6763.2 ms / 13.74 s CPU / 113 MiB, new default 1784.8 / 13.66 / 113, `--jobs 2` 6808.2 / 13.83 / 113, `--jobs 8` 1747.5. Page fingerprints and total bytes (20750592) matched every arm, and rejection codes matched the previous launch.
- [x] [serial] Switch through Clan and repeat installed defaults and rollback. r[onix.britton-mac-pro.pdf-png]
  - `onix-deploy --backend clan` activated `5fa9d964bed3` as generation 132 in the first boot slot without a reboot or new failed units. Generation 131's profile and closure, the rescue and management assets, and both slot payloads matched; this link-only change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-pdf-png` is the only changed readback.
  - After activation the installed link is the new default, so the live comparison used the same binary's `--jobs 2` for the previous pair. Two rotations: default / `--jobs 8` 1780.2 / 1748.3 ms against 6838.1 ms at the pair (0.260×), CPU 13.60 vs 13.79 s, RSS 113 vs 113 MiB. Page fingerprints and total bytes matched every arm; the staged pre-deploy run had already compared the new binary against the previous installed one (1784.8 vs 6763.2 ms).
