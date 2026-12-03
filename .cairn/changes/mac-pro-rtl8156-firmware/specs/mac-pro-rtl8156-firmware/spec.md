## ADDED Requirements

### Requirement: Stage firmware for an RTL8156 spare on the Mac Pro

r[onix.britton-mac-pro.rtl8156-firmware] The Mac Pro MUST expose the existing pinned `rtl8156a-2.fw` and `rtl8156b-2.fw` files in the running kernel's firmware search path. The change MUST preserve the existing RTL8153B firmware and MUST NOT reprobe a device, change the network policy, or add a new firmware source.

#### Scenario: Activate RTL8156 firmware readiness

- **GIVEN** the existing `r8152` driver and the Mac Pro's preferred USB Ethernet path
- **WHEN** Clan switches to the qualified Mac-only generation
- **THEN** both requested RTL8156 files and the previous RTL8153B file are present with their verified bytes
- **AND** the current management NIC, route, and pinned SSH remain available without reboot or reprobe
