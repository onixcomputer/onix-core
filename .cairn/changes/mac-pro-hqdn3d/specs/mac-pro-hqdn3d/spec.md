## ADDED Requirements

### Requirement: Banked hqdn3d preset

r[onix.britton-mac-pro.hqdn3d] The Mac Pro MUST expose an opt-in two-thread hqdn3d preset on the first performance bank with the qualified luma and chroma strengths. It MUST preserve stock frames and meet the measured elapsed, CPU and memory bounds while leaving stock FFmpeg and the other presets unchanged.

#### Scenario: Denoise lightly before encoding

- **GIVEN** a progressive clip with temporal noise and the installed options file
- **WHEN** the operator runs FFmpeg on CPUs 4–11 with those options
- **THEN** the filtered frames match stock hqdn3d at the qualified speedup
