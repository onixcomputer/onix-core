## ADDED Requirements

### Requirement: Opt-in bounded Zstandard deltas on the Mac Pro

r[onix.britton-mac-pro.zstd-delta] The Mac Pro MUST expose opt-in native Zstandard presets for packing and restoring a delta against an unchanged base. The qualified delta MUST restore the target byte-for-byte using its base, meet the measured size and resource bounds, and reject the tested unrelated base and truncated stream. Ordinary archives and existing system defaults MUST remain unchanged.

#### Scenario: Restore a related release with its retained base

- **GIVEN** a trusted delta, its exact retained base, and the producer's checksum records
- **WHEN** the operator verifies the base and restores the target with the preset
- **THEN** the restored target matches its expected SHA-256 before publication
