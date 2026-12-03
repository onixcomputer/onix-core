## Mac Pro RTL8156 firmware readiness

- [x] [serial] Inspect the running driver, firmware search path, and the USB management baseline. r[onix.britton-mac-pro.rtl8156-firmware]
  - Generation 19's `r8152` lists RTL8156 A/B firmware and recognizes `0bda:8156`; neither file was in the firmware bundle. The only attached Realtek NIC was the active RTL8153 through the dock at 480 Mb/s USB.
- [x] [serial] Prebuild and compare exact firmware, boot, and management inputs. r[onix.britton-mac-pro.rtl8156-firmware]
  - The existing nine firmware files are byte-identical. Only the two RTL8156 blobs were added; decompressed bytes match the pinned `linux-firmware` source. The kernel, profile commands, SSH and network units and keys match generation 19. All 2,152 initrd entries matched after normalizing only the relocated module-store path and its symlink targets. Neither new blob is in the initrd. Targeted `nixfmt` passed.
- [x] [serial] Switch from main via Clan and verify firmware search, the previous boot slot, and pinned management without reprobe. r[onix.britton-mac-pro.rtl8156-firmware]
  - `onix-deploy --backend clan` activated generation 20 from `8650574ecf77` in slot 1. Canonical Cairn validation and all three gates passed. The boot ID, generation 19's slot 2 payload, and rescue files matched the baseline; there were no new failed units.
  - The active kernel search path contains the exact built bytes for all three blobs. The RTL8153 retained its driver, USB path and device number, ifindex, carrier and transition count. Pinned SSH and USB/Wi-Fi routes matched the baseline. No adapter was reprobed or added as part of the switch; a physical RTL8156 is still needed to prove firmware consumption and throughput.
