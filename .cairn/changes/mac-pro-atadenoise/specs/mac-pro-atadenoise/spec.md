## ADDED Requirements

### Requirement: Banked atadenoise preset

r[onix.britton-mac-pro.atadenoise] The Mac Pro MUST expose an opt-in four-thread `atadenoise` preset on the first performance bank that preserves stock output frames while meeting the measured elapsed, CPU and memory bounds. Stock FFmpeg, other presets and system policy MUST remain unchanged.

#### Scenario: Denoise a noisy SDR clip

- **GIVEN** a noisy 8-bit 4:2:0 SDR clip and the installed options file
- **WHEN** the operator runs FFmpeg on CPUs 4–11 with those options
- **THEN** the filtered frames match stock atadenoise at the qualified speedup
