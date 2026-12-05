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

## Onboard 10GbE: physical link test

## Management uplink: USB 2.0 cap

On generation 181 (Asahi kernel 7.3.7), the only cabled uplink is `enu1u4`, a Realtek "USB 10/100/1000 LAN" adapter. Its USB descriptor reports bcdUSB 2.10 and the bus enumerates it at 480 Mb/s (`/sys/bus/usb/devices/5-1.4/{version,speed}`), while its Ethernet PHY negotiates 1000 Mb/s. The USB 2.0 transport, not the PHY, therefore bounds management and bulk traffic at roughly 480 Mb/s. Both onboard `atlantic` ports remain administratively up with no carrier, so the staged USB-3 RTL8156 adapter or a cable to an onboard port is the remaining physical step; Wi-Fi (`wld0`) holds a second default route at metric 1025 and is otherwise unused.


On generation 19 (Asahi kernel 7.3.4), both built-in `atlantic` ports were administratively up and advertised `10000baseT/Full` with autonegotiation on, but neither had carrier. The [Switchtec uplink](https://github.com/AsahiLinux/linux/commit/637f7d2c731f) to the host was PCIe Gen4 ×8. Linux's boot log and live link registers agreed on the downstream paths:

| Interface | NIC | Switch downstream port | Negotiated PCIe | Target PCIe speed |
|---|---|---|---|---|
| `end0` | `0001:06:00.0` | `0001:02:03.0` | 2.5 GT/s ×1 | 16 GT/s |
| `end1` | `0001:07:00.0` | `0001:02:04.0` | 2.5 GT/s ×1 | 16 GT/s |

The slow links are at the NICs, not the host uplink. If they stay at Gen1 ×1 with carrier and traffic, the ceiling is 2.0 Gb/s per direction before PCIe packet overhead, regardless of what copper Ethernet negotiates. This no-carrier snapshot does not identify why higher rates were not negotiated.

1. Leave the USB management NIC and cable connected. Use a second known-good Cat6a cable from one onboard port to a verified 10GBASE-T peer, directly or on an isolated test VLAN. Use test-only static addresses with no DHCP, router advertisements, or default gateway on that segment. Keep a local console available.
2. Record `ethtool <port>` and `current_link_speed` and `current_link_width` for the NIC and its parent before traffic and during load. Verify carrier, full duplex, and the peer's negotiated rate. Check that a route lookup from the test address selects the test interface and that fresh pinned management SSH still works.
3. Run finite `iperf3` forward and reverse tests with client and listener bound to the test addresses and inspect actual throughput. Also verify a checksummed transfer in each direction. Compare interface error counters and new `atlantic`, AER, and DART/IOMMU messages. A fast copper negotiation alone is not a pass; a link that stays Gen1 ×1 cannot deliver 10GbE throughput. Test the other port separately, then remove only the temporary test addresses and listener. Do not force PCIe retraining or switch the management route as part of this test.
