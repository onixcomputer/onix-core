## ADDED Requirements

### Requirement: Run BBR on the Mac Pro's uplink

r[onix.britton-mac-pro.bbr] The Mac Pro MUST load `tcp_bbr` and use `bbr` as the default TCP congestion control. It MUST NOT change the default queueing discipline, route metrics, or Tailscale settings.

#### Scenario: Confirm the active controller

- **GIVEN** the Mac Pro has booted the generation with this change
- **WHEN** an operator reads `net.ipv4.tcp_congestion_control`
- **THEN** it reports `bbr`
- **AND** `tcp_available_congestion_control` includes `bbr`
