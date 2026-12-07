## ADDED Requirements

### Requirement: The host exposes the Apple Video Decoder through VA-API

r[onix.britton-mac-pro.avd] The Mac Pro MUST expose the pinned Asahi VA-API backend for VP9 decode without a desktop session or a software-decoder fallback.

#### Scenario: Decode a known VP9 input through AVD

- **GIVEN** the active Mac Pro kernel exposes the AVD devices
- **WHEN** FFmpeg decodes a VP9 sample with VA-API and downloads its frames
- **THEN** hardware-produced frames match the same input's software reference

### Requirement: The host supplies matching peripheral firmware without changing its live link

r[onix.britton-mac-pro.peripheral-firmware] The Mac Pro MUST supply the RTL8153B-2 firmware and signed wireless regulatory database in its NixOS firmware search path without reprobe or Wi-Fi association during activation.

#### Scenario: Check firmware after the live switch

- **GIVEN** the USB adapter provides the working wired management path
- **WHEN** Clan activates the updated system over pinned Tailscale OpenSSH
- **THEN** the kernel firmware search path contains both inputs and pinned SSH still works over the unchanged wired link
