## Mac Pro RTL8156 firmware readiness

- [x] [serial] Inspect the running driver, firmware search path, and the USB management baseline. r[onix.britton-mac-pro.rtl8156-firmware]
  - Generation 19's `r8152` lists RTL8156 A/B firmware and recognizes `0bda:8156`; neither file was in the firmware bundle. The only attached Realtek NIC was the active RTL8153 through the dock at 480 Mb/s USB.
- [x] [serial] Prebuild and compare exact firmware, boot, and management inputs. r[onix.britton-mac-pro.rtl8156-firmware]
  - The existing nine firmware files are byte-identical. Only the two RTL8156 blobs were added; decompressed bytes match the pinned `linux-firmware` source. The kernel, profile commands, SSH and network units and keys match generation 19. All 2,152 initrd entries matched after normalizing only the relocated module-store path and its symlink targets. Neither new blob is in the initrd. Targeted `nixfmt` passed.
- [ ] [serial] Switch from main via Clan and verify firmware search, the previous boot slot, and pinned management without reprobe. r[onix.britton-mac-pro.rtl8156-firmware]
