## ADDED Requirements

### Requirement: The Asahi kernel pin carries the current linux-asahi

r[onix.britton-mac-pro.asahi-pin] The Mac Pro MUST run the `nixos-apple-silicon` revision d01179ea (linux-asahi 7.3.7) with the DART and Broadcom device-ID patches applied locally and the AQC113 fix taken from upstream. The generation MUST boot the Mac Pro with the suite's launchers intact.

#### Scenario: Boot the bumped generation

- **GIVEN** the deployed generation on the Mac Pro's secondary slot
- **WHEN** the host reboots
- **THEN** it comes up on kernel 7.3.7 with the existing boot, network and
  launcher checks passing
