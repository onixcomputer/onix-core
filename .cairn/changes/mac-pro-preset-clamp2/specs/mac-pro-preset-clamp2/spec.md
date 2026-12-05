## ADDED Requirements

### Requirement: Clamped data presets

r[onix.britton-mac-pro.preset-clamp] The Mac Pro MUST run the Zstandard stream preset, the SHA-256 batch and the JSON reporting preset under a 1024 uclamp floor. It MUST keep their worker counts, buffers, ordering, output bytes and validation exactly as previously qualified.

#### Scenario: Hash a file set under the clamp

- **GIVEN** a readable file list
- **WHEN** the operator runs `mac-pro-sha256sum FILES...`
- **THEN** the same ordered manifest appears at the clamped wall and CPU
