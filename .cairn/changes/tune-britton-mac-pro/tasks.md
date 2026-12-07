## Host module

- [x] [serial] Enable the pinned headless Asahi graphics stack and verify Vulkan can open the physical GPU. r[onix.britton-mac-pro.hardware-gpu]
  - `vulkaninfo --summary` without a display found Apple M2 Ultra (G14D B1) as an integrated GPU using Honeykrisp / Mesa 26.2.6. The Asahi DRI library is installed; llvmpipe is also available as a software device.
- [x] [serial] Enable LZ4 zram and verify active RAM-only swap at the configured cap. r[onix.britton-mac-pro.hardware-swap]
  - `/dev/zram0` is the only active swap device, with a 32 GiB logical capacity, selected `lz4` compression, and no writeback device.
- [x] [serial] Bound the local Nix build budget and verify settings and daemon access. r[onix.britton-mac-pro.hardware-builds]
  - Live Nix read back six jobs, three cores per job, and sandboxing enabled. The local daemon responded.

## Rollout

- [x] [serial] Build, activate, and verify the Mac Pro generation with the same kernel, USB Ethernet, pinned tailnet SSH, and rescue boot options. r[onix.britton-mac-pro.hardware-gpu] r[onix.britton-mac-pro.hardware-swap] r[onix.britton-mac-pro.hardware-builds]
  - Clan activated `system-4-link` (`d8nvdxvh50rndgp0wd8xjlzi62brkp2f`) over pinned OpenSSH through Tailscale. USB Ethernet retained its LAN address and reached its gateway; the Aspen3 jump was unavailable for an independent USB SSH check.
  - The kernel, initrd, boot ID, and m1n1, GRUB, installer, original rescue menu, and vendor firmware hashes were unchanged. Slot 1 references the new closure, generation 3 and slot 2 were retained, and the installed menu passed `grub-script-check`. No reboot.
