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
- [x] [serial] Switch from main with the Clan backend and verify the active setting, matched I/O and management/recovery paths. r[onix.britton-mac-pro.nvme-read-ahead]
  - Generation 8 at `920024c702` started the unit without a reboot or failed units. The root disk reports 1024 KiB; the other Apple namespaces stay at 128 KiB and the scheduler stays `mq-deadline`. The boot ID, kernel, initrd, pinned SSH, USB route, and Tailscale match the baseline. Slot 1 contains the active payload; prior slot 2 and the recovery and firmware hashes match.
  - Initial post-switch cold read: 2040.9 ms; the bulk reader's 5.614 GB/s was below the pre-switch median margin. A same-generation counterbalanced rerun (1024, 128, 128, 1024 KiB) used the real unit stop/start actions and proved the readback in both states. Loaded cold medians were 5457.5 ms at 128 KiB and 2216.8 ms at 1024 KiB; paired bulk medians were 5.713 and 6.349 GB/s respectively. The live setting was left at 1024 KiB, scratch was removed, and no matching storage faults appeared.
