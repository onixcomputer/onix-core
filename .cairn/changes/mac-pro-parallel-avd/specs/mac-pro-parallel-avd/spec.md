## ADDED Requirements

### Requirement: The Mac Pro offers explicit dual-engine decoder placement

r[onix.britton-mac-pro.avd-parallel] The Mac Pro MUST provide opt-in systemd slices limited to their respective existing physical video and media-control device pair plus the existing DRM render device. Device selection MUST use stable platform aliases and MUST NOT grant Unix device access or change the default FFmpeg path.

#### Scenario: Decode two VP9 streams concurrently

- **GIVEN** an authorized operator starts one eligible decoding job in each slice
- **WHEN** both jobs decode the qualification fixture concurrently
- **THEN** they use distinct physical engines, match the software frame bytes, and each clears 30 fps
- **AND** aggregate decode throughput is at least 35% greater than the default concurrent placement without more than 15% extra process CPU time per frame

#### Scenario: Activate the slice definitions

- **GIVEN** the change passes exact native prebuild
- **WHEN** Clan switches from main
- **THEN** no media jobs are started automatically and the previous boot payload, kernel, and management path remain intact
