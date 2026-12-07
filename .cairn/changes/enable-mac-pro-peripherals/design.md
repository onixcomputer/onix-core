## Findings

| Hardware | Live evidence and limitation |
| --- | --- |
| CPU / memory / NVMe | 24 CPUs, about 189 GiB of usable RAM, Apple NVMe bound and the ext4 NixOS root active. Leave the macOS partitions untouched. |
| GPU / AVD | The Asahi Vulkan GPU is verified. Both AVD devices bind; a temporary VA-API backend decoded eight VP9 frames byte-for-byte against software. The current firmware exposes VP9 profiles 0 and 2; this change does not enable more codecs. |
| Ethernet | Both AQC113 ports bind `atlantic` and have DHCP configured. Neither has carrier now; the log records an earlier 1 Gb/s link on `end0`, not a verified data path. The USB Realtek adapter carries management and runs at a 1 Gb/s Ethernet link, via a 480 Mb/s USB hop. Its firmware request returned `ENOENT`. |
| Wi-Fi / Bluetooth | `brcmfmac` loaded BCM4388 firmware; no association was attempted. The kernel reported a missing regulatory database. The Bluetooth function is `14e4:5f72` and matches `hci_bcm4377`, but has no `of_node`. Both the live `bluetooth0` node and the J180d DTB embedded in `/boot/m1n1/boot.bin` have `apple,sumatra` but lack the `reg` property needed to match that PCI function. The pinned [J180d device tree](https://raw.githubusercontent.com/AsahiLinux/linux/asahi-7.3.4-2/arch/arm64/boot/dts/apple/t6022-j180d.dts) includes it, and both model-specific `.bin` and `.ptb` firmware files are installed. Test an updated boot device tree with physical recovery; BlueZ cannot fix the absent HCI device. |
| HDMI / analog audio | The DRM connector has a monitor and advertises modes. Onboard ALSA exposes a J180 card and jack input. Keep the Asahi audio defaults and test the picture and the headphone jack at the console. Do not bypass speaker protection or force an unrelated UCM profile. |
| USB / Thunderbolt / PCIe | Keyboard and hub enumerate. Type-C controllers register, but there is no live Thunderbolt domain. The installed J180d DTB also lacks the pinned source's USB4 NHI aliases. USB3 on each port, Thunderbolt links, and add-in PCIe slots need physical devices. PCIe and DisplayPort tunneling and DP Alt Mode are still work in progress in the [Asahi M2 support matrix](https://asahilinux.org/docs/platform/feature-support/m2/). |

## Enablement

Use the pinned Asahi `avd.vaapi-support` option to put `asahi_drv_video.so` in the existing graphics driver path. Use existing `wireless-regdb` and copy only `rtl8153b-2.fw` from the pinned `linux-firmware` derivation, avoiding a whole firmware tree in the target closure. The live firmware loader should be able to find these files after the switch; do not force the running Realtek adapter or WLAN driver to reload.

## Rollout and remaining physical checks

Compare the candidate kernel, initrd and management units with the active system. Use Clan's Tailscale route with strict host verification. Verify the active decoder by decoding the same VP9 sample through the installed driver, not by profiles alone. Verify the firmware search path and a fresh SSH connection. Keep the previous profile and the original rescue entry.

Test built-in Ethernet by plugging a second cable into each port in turn while keeping the USB management adapter attached; check DHCP, negotiation and traffic before moving the management route. Test the HDMI port and analog headphone jack locally. Investigate the Bluetooth DT handoff and Thunderbolt with physical recovery available before any boot change. The Asahi matrix lists internal speakers, HDMI audio, hardware video encoding and ProRes as not ready on this configuration; do not claim them working. No sleep/wake or cold boot is issued remotely.
