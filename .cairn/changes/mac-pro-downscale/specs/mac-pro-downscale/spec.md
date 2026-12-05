## ADDED Requirements

### Requirement: Banked 4K downscale preset

r[onix.britton-mac-pro.downscale] The Mac Pro MUST expose an opt-in two-thread spline 4K→1080p scaler preset for the first performance bank. The qualified path MUST produce identical scaled frames with lower elapsed time and bounded CPU and memory, and MUST leave stock FFmpeg and other presets unchanged.

#### Scenario: Make a 1080p proxy from 4K SDR

- **GIVEN** a 4:2:0 BT.709 4K input and the installed options file
- **WHEN** the operator runs FFmpeg on CPUs 4–11 with those options
- **THEN** the output frames match stock spline scaling at the qualified speedup
