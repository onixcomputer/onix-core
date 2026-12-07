## ADDED Requirements

### Requirement: The Mac Pro uses Wi-Fi as a lower-priority backup

r[onix.britton-mac-pro.backup-wifi] The Mac Pro MUST associate with the operator-authorized Wi-Fi profile without interrupting USB Ethernet. The Wi-Fi profile MUST stay outside the repository and Nix store. USB Ethernet MUST remain the preferred default when both links are up.

#### Scenario: Verify two usable links with USB preferred

- **GIVEN** the USB Ethernet link is routable and the authorized wireless network is reachable
- **WHEN** the Mac associates on `wld0` and receives a DHCP lease
- **THEN** the default route remains on USB Ethernet and an interface-bound network probe succeeds over Wi-Fi
- **AND** pinned Tailscale OpenSSH continues working
