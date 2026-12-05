## Mac Pro banked lossless AVIF

- [x] [serial] Compare AVIF job budgets and select the pinned shape. r[onix.britton-mac-pro.avif]
  - Three rotated trials at 2160p / 1440p: stock 1506.7 / 689.6 ms, four pinned 1479.6 / 684.7, eight pinned 1095.5 / 503.9, eight wide 1138.3 / 561.5. Median CPU was 4916 → 4928 and 2251 → 2253 ms at eight pinned jobs; peak RSS rose from 317 → 346 MiB and 147 → 153 MiB.
  - Four pinned jobs did not improve on stock; eight pinned jobs cut wall time by 27% on both layouts with flat CPU. Every arm produced identical AVIF bytes. Select eight pinned jobs.
- [x] [serial] Build the exact Mac-only launcher and verify byte identity. r[onix.britton-mac-pro.avif]
  - The `6wqin9n1` closure adds only `/etc/mac-pro-avif`, using the existing libavif encoder. Existing `/etc`, profile, kernel, initrd, firmware and boot hook matched generation 113. Targeted `nixfmt` passed.
  - Six exact rotations gave stock → launcher medians of 1504.9 → 1132.8 ms at 2160p and 713.3 → 557.4 ms at 1440p; median CPU was 4962 → 5035 and 2271 → 2373 ms, with peak RSS 331 → 347 MiB and 148 → 162 MiB. Every AVIF was byte-identical to the installed preset at the same size.
- [x] [serial] Switch through Clan and repeat the installed encode and rollback checks. r[onix.britton-mac-pro.avif]
  - `onix-deploy --backend clan` activated `0834aced0abf` as generation 114 in EFI slot 1 without a reboot or new failed units. Generation 113's profile and slot 2 payload, rescue files, management, storage and previous presets matched.
  - Six live rotations gave stock → launcher medians of 1507.3 → 1112.9 ms at 2160p and 704.4 → 531.8 ms at 1440p; median CPU was 4960 → 4936 and 2272 → 2316 ms, with peak RSS 331 → 347 MiB and 147 → 150 MiB. Every AVIF was byte-identical at the same size, and temporary fixtures were removed.
