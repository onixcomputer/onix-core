## Problem

The J180d Mac Pro logs PCIe DART translation faults and cannot sustain clean transfers on either onboard Aquantia port. The booted device tree lacks the Broadcom Bluetooth function node. Wi-Fi and Bluetooth are not viable management links. USB Ethernet over Tailscale is the working route.

## Change

- Restore per-stream DART TLB invalidation in the Mac Pro kernel while leaving address translation enabled.
- Backport the Asahi AQC113 filter fixes to the same kernel and stage BlueZ for controller qualification.
- Build the candidate kernel, initrd and Asahi stage-2 bundle independently of deployment. Use the pinned kernel's existing J180d Bluetooth node, not an override with guessed calibration data.

## Rollout

Do not write the Mac's ESP, switch its generation, rebind peripherals or reboot remotely. Verify a restorable off-machine backup and check the ext4 volume offline before local boot qualification. Keep the existing loaders, rescue entry, macOS and USB management route available.
