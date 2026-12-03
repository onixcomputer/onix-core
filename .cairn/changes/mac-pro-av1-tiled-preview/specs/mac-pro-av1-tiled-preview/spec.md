## ADDED Requirements

### Requirement: Offer decoder-friendly AV1 preview encoding

r[onix.britton-mac-pro.av1-tiled-preview] The Mac Pro MUST expose opt-in SVT-AV1 parameters for a 2×2 tile grid at the existing preview parallelism level. It MUST NOT change the default preview commands, decoder assignment, or CPU policy.

#### Scenario: Make a 1080p preview for CPU playback

- **GIVEN** a tagged 1080p SDR input and an SVT-AV1 preview encode
- **WHEN** the operator passes the tiled preview parameters
- **THEN** stock dav1d decodes every frame with unchanged geometry and cadence and the output meets the timing, color, size and fidelity gates
