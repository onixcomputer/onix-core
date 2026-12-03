## Mac Pro background CPU placement

- [x] [serial] Qualify the efficiency CPU mask against unrestricted background placement. r[onix.britton-mac-pro.efficiency-slice]
  - On generation 21, all eight encodes returned the same SHA-256. Unrestricted timings were 1419, 1689, 1466, and 1450 ms; efficiency-only timings were 1124, 1067, 1176, and 1058 ms. The median fell from 1458 to 1095.5 ms (24.9%). All worker masks were checked and the transient services were stopped.
- [x] [serial] Build the slice and verify unchanged boot and management inputs. r[onix.britton-mac-pro.efficiency-slice]
  - The exact AArch64 closure `l193xnvvaza0jfs6l0z88f18nfr1ijqh` preserved the kernel, initrd, firmware, profile commands, SSH and Tailscale configuration, NVMe read-ahead unit, and both video-decoder slices. The new unit has no automatic start dependency. Targeted `nixfmt`, canonical Cairn validation, and all three gates passed.
- [x] [serial] Switch from main via Clan and qualify placement and encode parity on the active generation. r[onix.britton-mac-pro.efficiency-slice]
  - `onix-deploy --backend clan` activated generation 22 from `534485e408` in EFI slot 1. Strict pinned SSH, the USB/Wi-Fi routes, the running kernel and boot ID, generation 21's slot 2 payload, and the rescue files were unchanged. No new systemd units failed.
  - The installed scope and all eight background workers inherited `0-3,12-15`; the foreground encoder retained `0-23`. The four unrestricted timings were 1518, 1802, 1528, and 1539 ms; efficiency-only timings were 1291, 1125, 1177, and 1146 ms. The median fell from 1533.5 to 1161.5 ms (24.3%), with an identical SHA-256 for every encode. All transient benchmark services were stopped.
