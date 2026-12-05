## ADDED Requirements

### Requirement: Paired H.264 renders

r[onix.britton-mac-pro.x264-pair] The Mac Pro MUST expose an opt-in launcher that renders two local videos concurrently to H.264 `veryfast` CRF 23 Matroska, the first on CPUs 4–11 and the second on 16–23, keeping x264's automatic thread count inside each bank. It MUST keep each output within the qualified size and quality of its serial render, refuse wrong operand counts, unknown flags, unreadable inputs, existing outputs and colliding outputs, cancel the sibling when one job fails, and leave the single-file launcher unchanged.

#### Scenario: Render two H.264 copies at once

- **GIVEN** two readable videos and two new output paths
- **WHEN** the operator runs `mac-pro-x264-pair IN0 OUT0 IN1 OUT1`
- **THEN** both renders appear at the qualified dual-bank wall time
