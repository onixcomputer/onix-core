## Design

Use NixOS `networking.supplicant.wld0` with an external WPA profile at `/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf`. Provision a derived WPA PSK over pinned SSH stdin, with no SSID or credential in the Nix configuration, shell arguments, or receipts. Keep the directory root-only (0700) and the profile read-only to other users (0600). Do not enable a general-purpose network manager.

Use the existing NixOS networkd DHCP configuration. It already gives wireless clients metric 1025 and gives the live USB Ethernet IPv4 route metric 1024 and its IPv6 Router Advertisement route metric 512. Networkd handles each lease and resolved supplies link DNS. Leave the wired unit, networkd configuration, and Tailscale service unchanged. DHCP routes must be checked after association because the two interfaces can address the same LAN.

## Verification

Verify the configured wireless network is visible before activation if possible. After switching, require a completed association and an IPv4 DHCP address on `wld0`. Compare kernel-selected normal routing and test a separate HTTPS request bound to each interface. Confirm USB Ethernet retained its identity, address and carrier, and that a fresh pinned SSH session over Tailscale reaches the new profile. Do not unplug the management cable for a failover test.
