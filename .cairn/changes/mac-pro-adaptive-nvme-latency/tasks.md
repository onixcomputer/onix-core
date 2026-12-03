## Mac Pro adaptive NVMe protection

- [x] [serial] Compare the latency targets on the physical Apple NVMe. r[onix.britton-mac-pro.adaptive-nvme-latency]
  - Three rotated comparisons measured 833 → 1,856 foreground IOPS, p99 of 3.195 → 2.343 ms, p99.9 of 3.916 → 3.260 ms, and bulk throughput of 7.118 → 7.100 GB/s with the 750 µs / 25 ms pair. The 1,250 µs foreground target did not double IOPS. Both configured kernel targets were read back.
- [x] [serial] Build the exact Mac-only candidate and compare existing boot, queue, and management inputs. r[onix.britton-mac-pro.adaptive-nvme-latency]
  - The `x74vsrg612r81dvhmxlci3vh6bbal4bx` closure preserved the kernel, initrd, EFI hook, firmware, system profile, management units, read-ahead, and every existing slice including the fixed cap. Both new units contain the intended targets, no fixed caps, and no automatic start dependency. Targeted `nixfmt` passed.
- [ ] [serial] Switch through Clan from main; verify the installed hierarchy, mixed and standalone throughput, and boot recovery. r[onix.britton-mac-pro.adaptive-nvme-latency]
