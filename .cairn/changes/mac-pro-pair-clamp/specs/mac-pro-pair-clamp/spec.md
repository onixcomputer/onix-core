## ADDED Requirements

### Requirement: Clamped paired renderers

r[onix.britton-mac-pro.pair-clamp] The Mac Pro MUST run the AV1 and H.264 pair launchers' per-bank encodes under a 1024 uclamp floor while keeping their bank assignment, presets, depths, output bytes and validation unchanged.

#### Scenario: Render a 4K pair under the clamp

- **GIVEN** two readable videos and two new outputs
- **WHEN** the operator runs `mac-pro-av1-pair` or `mac-pro-x264-pair`
- **THEN** both outputs appear at the clamped wall and CPU
