## Mac Pro backup Wi-Fi

- [x] [serial] Configure a persistent `wld0` supplicant with the authorized profile outside Nix and Git. r[onix.britton-mac-pro.backup-wifi]
  - Built the `wld0`-only candidate (`0fkyipgs2zn0q3xcpn58rxkfrxlp7mhz`) with byte-identical kernel, initrd, wired and wireless networkd profiles, SSH and Tailscale units. No credential file was installed and the candidate was not activated.
  - On generation 6 the existing `supplicant-wld0.service` was already enabled at boot. Installed the authorized profile in its root-only state directory (`0700`, file `0600`), then verified DHCP and Wi-Fi-bound HTTPS after restarting only the supplicant. USB remained preferred for IPv4 and IPv6.
- [x] [serial] Verify association, DHCP and bound traffic without disturbing the preferred USB route or pinned SSH. r[onix.britton-mac-pro.backup-wifi]
  - On generation 5, `brcmfmac` scans and basic radio queries returned `EIO` before authentication. A radio-only rebind stalled in `brcmf_pcie_remove` → `synchronize_irq`, leaving the PCI function unbound. USB kept ifindex 5, carrier and its preferred route; a fresh pinned Tailscale SSH connection reached generation 5.
  - A temporary generation 6 test associated at 5580 MHz and obtained its own DHCP lease at IPv4 route metric 1025. A Wi-Fi-bound HTTPS request returned HTTP 200 from that lease's source address while USB stayed preferred. It was followed by the persistent setup above.

After the operator's `fsck` recovery, pinned Tailscale SSH confirmed generation 6 booted and `brcmfmac` bound. A scan with no networks configured found 38 BSSIDs across 2.4, 5 and 6 GHz while leaving USB management unchanged.

- [ ] [serial] Verify Tailscale with USB Ethernet disconnected before qualifying an onboard port. r[onix.britton-mac-pro.backup-wifi]
  - The timed controller-only route test did not establish failover: the bidirectional SSH transfer passed, but the USB interface still carried inbound underlay traffic. The temporary route, timer and captures were removed. Both onboard ports report no carrier. At the Mac, disconnect USB Ethernet first and verify pinned SSH over Wi-Fi alone; reconnect USB if needed. Only then connect the cable to an onboard port.

If an independent USB fallback is needed, the running kernel ships `mt7921u` and recognizes Netgear A8000 (`0846:9060`). Its two MediaTek firmware files are available from pinned `linux-firmware` but absent from the active closure. Supply them for that adapter, then test association, DHCP and interface-bound traffic without replacing the USB Ethernet default.
