## SquashFS processor budget

- [x] [serial] Probe decode processors on a 256 MiB xz image. r[onix.britton-mac-pro.squashfs-restore]
  - 2 processors 4.7 ms / 9.58 s CPU / 38 MiB; 4 2.4 / 9.52 / 39; 6 1.6 / 9.50 / 40; 8 1.2 / 9.47 / 39. Every arm reproduced the tree manifest and CPU is flat, so default to eight and keep `--jobs 1..8`.
- [x] [serial] Build the exact launcher and verify tree identity, gates and rejections. r[onix.britton-mac-pro.squashfs-restore]
  - The `xd2myr0p` closure changes only the `mac-pro-squashfs-restore` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 130. Targeted `nixfmt` passed.
  - Two exact rotations on a 256 MiB xz image: installed 2362.8 ms / 9.49 s CPU / 38 MiB, default (eight) 1189.7 / 9.46 / 38, `--jobs 4` 2369.3 / 9.52 / 39, `--jobs 8` 1192.3 / 9.46 / 38. Every arm reproduced the tree manifest, invalid counts and operands exited 64, and an existing destination or missing image exited 66.
- [x] [serial] Switch through Clan and repeat installed processor checks and rollback. r[onix.britton-mac-pro.squashfs-restore]
  - `onix-deploy --backend clan` activated `9c8350f25115` as generation 131 in the second boot slot without a reboot or new failed units. Generation 130's profile and closure, the rescue and management assets, and both slot payloads matched; this link-only change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-squashfs-restore` is the only changed readback.
  - After activation the installed link is the new launcher, so the live comparison used the same binary's `--jobs 4` to reproduce the previous width. Two rotations: default / `--jobs 8` 1190.9 / 1191.2 ms against 2368.0 ms at four processors (0.503×), CPU 9.46 vs 9.52 s, RSS 38 vs 38 MiB. Every arm reproduced the tree manifest, and the staged pre-deploy run had already compared the new binary against the previous installed one (1189.7 vs 2362.8 ms).
