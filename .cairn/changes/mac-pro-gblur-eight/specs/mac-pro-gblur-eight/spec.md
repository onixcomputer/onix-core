## MODIFIED Requirements

### Requirement: Banked gblur preset

r[onix.britton-mac-pro.gblur] The Mac Pro MUST expose an opt-in eight-thread Gaussian blur preset with sigma 1.5 on the first performance bank. It MUST preserve stock frames and meet the measured elapsed, CPU and memory bounds while leaving stock FFmpeg and the other presets unchanged.

#### Scenario: Blur a clip for a defocus effect

- **GIVEN** a progressive clip and the installed options file
- **WHEN** the operator runs FFmpeg on CPUs 4-11 with those options
- **THEN** the blurred frames match stock gblur at the qualified speedup
