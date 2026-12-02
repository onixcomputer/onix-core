## Mac Pro internal NVMe

- [x] [serial] Compare read-ahead values under matched I/O and restore the baseline. r[onix.britton-mac-pro.nvme-read-ahead]
  - Three rotated blocks read 2,263,023,616 bytes from storage on every cold arm and matched the pinned model digest. No management, boot or kernel error changes. Scratch files were removed.

  | Read-ahead (KiB) | Idle cold median (ms) | Loaded cold median (ms) | Bulk median (GB/s) | Random p95 median (µs) |
  | ---: | ---: | ---: | ---: | ---: |
  | 128 | 1444.9 | 4632.1 | 6.875 | 123.4 |
  | 512 | 1173.3 | 3235.6 | 6.887 | 122.4 |
  | 1024 | 1153.6 | 2132.8 | 6.864 | 123.4 |

- [x] [serial] Prebuild the Mac-only policy, confirm its apply and rollback, and leave boot and network inputs intact. r[onix.britton-mac-pro.nvme-read-ahead]
  - Native system derivation retained the current kernel, initrd, SSH config and root key. Its exact start and stop scripts read back 128 → 1024 → 128 KiB without switching or rebooting.
- [ ] [serial] Switch from main with the Clan backend and verify the active setting, matched I/O and management/recovery paths. r[onix.britton-mac-pro.nvme-read-ahead]
