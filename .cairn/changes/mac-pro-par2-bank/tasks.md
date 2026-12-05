## Mac Pro banked par2

- [x] [serial] Measure bank affinity for par2 creation and select the wrapper shape. r[onix.britton-mac-pro.par2-bank]
  - Three rotated trials on 256 MiB with 200 blocks and 10% redundancy: stock 485.7 ms / 1.234 s CPU; pinned default 487.2 ms / 0.802 s; pinned with `-t8` 476.3 ms / 0.845 s; bank 1 with `-t8` 476.2 ms / 0.840 s. All PAR2 files were byte-identical.
  - Pinning keeps wall time and cuts CPU by 35%, so the wrapper forwards arguments without forcing a thread count. Default bank 0 with optional `--bank 1`.
- [x] [serial] Build the exact wrapper and verify parity files and bounds. r[onix.britton-mac-pro.par2-bank]
  - The `k7kcl542` closure adds only `/etc/mac-pro-par2`; profile, kernel, initrd, firmware and boot hook matched generation 119. Targeted `nixfmt` passed.
  - Six exact rotations on 256 MiB: stock 488.3 ms / 1.261 s CPU; wrapper on bank 0 488.3 ms / 0.814 s; bank 1 489.2 ms / 0.799 s. Every PAR2 set was byte-identical at 26.9 MB, `par2 verify` passed, and invalid bank or no arguments exited 64.
- [x] [serial] Switch through Clan and repeat the installed parity checks and rollback. r[onix.britton-mac-pro.par2-bank]
  - `onix-deploy --backend clan` activated `3da81aab7a6b` as generation 120 in EFI slot 1 without a reboot or new failed units. Generation 119's profile and slot 2 payload, rescue files, management, storage and previous presets matched.
  - Six live rotations on 256 MiB: stock 484.1 ms / 1.237 s CPU; wrapper on bank 0 479.7 ms / 0.789 s; bank 1 478.5 ms / 0.796 s. PAR2 sets were byte-identical at 26.9 MB, `par2 verify` passed, invalid arguments exited 64, and temporary fixtures were removed.
