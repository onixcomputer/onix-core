## Mac Pro banked SHA-256 batch

- [x] [serial] Measure bank affinity for the four-worker batch and select the contract. r[onix.britton-mac-pro.sha-bank]
  - Four rotated trials on four 256 MiB files: stock 167.8 ms / 598 ms CPU; bank 0 139.6 ms / 512 ms; bank 1 133.2 ms / 498 ms. Manifests were byte-identical.
  - Pinning cuts wall by 17–21% and CPU by 14–17%. Select default bank 0 with optional `--bank 1`.
- [x] [serial] Build the exact preset and verify manifests and bounds. r[onix.britton-mac-pro.sha-bank]
  - The `5nrrvr5h` closure changes only the `mac-pro-sha256sum` profile command; kernel, initrd, firmware and boot hook matched generation 120. Targeted `nixfmt` passed.
  - Six exact rotations on four 256 MiB files: current 171.0 ms / 570 ms CPU; default bank 139.3 ms / 508 ms; bank 1 137.0 ms / 504 ms. Manifests were byte-identical, and `--bank 2`, bare `--bank` and no files exited 64 while `--` still separated operands.
- [ ] [serial] Switch through Clan and repeat the installed hash checks and rollback. r[onix.britton-mac-pro.sha-bank]

- [x] [serial] [withdrawn] Retire the bank pin after live requalification. r[onix.britton-mac-pro.sha-bank]
  - Three live six-rotation samples showed the pinned and unpinned presets identical in wall and CPU; the staged gain did not reproduce. Generation 122 restores the previous launcher (see `.cairn/changes/withdraw-mac-pro-sha-bank`).
