## Kernel changes

Keep the `nixos-apple-silicon` pin at `asahi-7.3.4-2` and add `boot.kernelPatches` only for `britton-mac-pro`. [Asahi issue #663](https://github.com/AsahiLinux/linux/issues/663) reports that removing the first-SID-only TLB flush introduced by [1143d0263e3a](https://github.com/AsahiLinux/linux/commit/1143d0263e3a) resolves DART faults and Wi-Fi failure on J180d. Restore the loop without changing timeout handling, stream mapping, or IOMMU isolation. This is a candidate until the local switch and endpoints pass DMA tests.

Backport the AQC113 changes from Asahi `asahi-7.3.6-1`: bound firmware-reported L2 filter counts and program only the slots assigned after the station-MAC slot. These fixes do not change Ethernet autonegotiation or PCIe link speed.

## Device tree and firmware

The live tree has the `apple,sumatra` Wi-Fi node but not a node for PCI function `0001:08:00.1`. The pinned kernel ships a `bluetooth0` alias and board type for J180d; correct the two PCI IDs to match the live BCM4388 before building its tree. Use the existing `system.build.m1n1` bundle: m1n1 must personalize the tree before handing it to U-Boot. A raw GRUB device tree override would bypass those fixups. `hci_bcm4377` must bind with the actual calibration properties and installed vendor firmware, not fabricated substitutes. Enable BlueZ in the candidate without powering on the controller at boot.

## Qualification order

1. At the local console, confirm restorable backups and check ext4 from rescue while unmounted. Retain ESP backup and an independent macOS recovery path.
2. Test the patched kernel with the unchanged loader and USB/Tailscale as the preferred route. Attach each onboard Ethernet port to a separate test path that does not offer a default route. Qualify both ports with bidirectional checksummed transfers and inspect the DART log; check that Wi-Fi can scan and pass bound traffic without route changes. A driver binding alone is not a pass.
3. Qualify the stage-2 bundle separately. It changes the device tree seen by the original boot entry as well, so keep a way to restore the exact previous bundle from macOS. Verify Bluetooth enumeration, scanning and pairing and retest USB, GPU/VA-API and recovery. Do not bypass the existing boot hook's stage-2 hash guard.

No local sensor key map is qualified; do not add guessed SMC sensor keys or change fan controls. Thunderbolt PCIe/DisplayPort tunneling, HDMI audio, speakers, hardware encoding, ProRes and ANE are not enabled by these changes.
