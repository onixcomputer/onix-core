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

## Deeper read-ahead window

- [x] [serial] Compare larger read-ahead windows against the deployed generation 9 policy. r[onix.britton-mac-pro.nvme-read-ahead]
  - Three rotated blocks stayed on `mq-deadline` and read all 2,263,023,616 bytes from storage on each cold arm, with the pinned model digest. The 4096 KiB arm won every loaded block and cleared all margins. Restored 1024 KiB, removed scratch, and found no matching storage faults.

  | Read-ahead (KiB) | Idle cold median (ms) | Loaded cold median (ms) | Bulk median (GB/s) | Direct random p95 median (µs) |
  | ---: | ---: | ---: | ---: | ---: |
  | 1024 | 1123.7 | 2167.8 | 6.753 | 136.2 |
  | 2048 | 1170.8 | 1606.0 | 6.760 | 132.1 |
  | 4096 | 1154.9 | 1212.1 | 6.765 | 132.1 |

- [x] [serial] Prebuild the Mac-only window and verify its apply and stop scripts while preserving the kernel, initrd and management settings. r[onix.britton-mac-pro.nvme-read-ahead]
  - The native candidate has identical kernel, initrd, OpenSSH config and authorized keys. Its exact built scripts and generation 9's start script read back 1024 → 4096 → 128 → 1024 KiB without switching. Formatting, native Cairn validation and proposal, design and tasks gates passed.
- [x] [serial] Switch from main via Clan, rerun the loaded cold-read gate and verify the previous boot slot. r[onix.britton-mac-pro.nvme-read-ahead]
  - Generation 10 at `2e3e188402` is active without reboot or new failed units. Real unit stop/start read back 4096 → 128 → 4096 KiB. The scheduler stays `mq-deadline`; the other namespaces stay at 128 KiB. Kernel, initrd, pinned root SSH, USB and Wi-Fi routes, Tailscale, previous slot 2, and five recovery and firmware hashes match the baseline. Slot 1 contains the active payload.
  - One short live trial ended its pressure reader before the baseline hash; no partial pair was scored. With a 12-second pressure reader, the first complete comparison missed the bulk margin. A mirrored comparison kept all eight valid legs, including a slow bulk leg at each setting. Combined medians at 1024 → 4096 KiB: loaded cold 2137.2 → 1209.2 ms, bulk 6.957 → 6.952 GB/s, idle cold 1122.6 → 1147.7 ms, and random p95 131.3 → 134.4 µs. All gates passed. The active setting stayed 4096 KiB, scratch was removed, and no matching storage faults appeared.
