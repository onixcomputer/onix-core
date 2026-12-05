## ADDED Requirements

### Requirement: Paired HEVC renders

r[onix.britton-mac-pro.x265-pair] The Mac Pro MUST expose an opt-in launcher that renders two local videos concurrently, the first on CPUs 4–11 and the second on 16–23, with HEVC `fast` CRF 24 Matroska at 8-bit by default and 10-bit with `--main10`, using the same height-aware thread shape as the single-file launcher. It MUST keep each output within the qualified size and quality of its serial render, refuse wrong operand counts, unknown flags, unreadable inputs, unreadable heights and existing or colliding outputs, cancel the sibling when one job fails, and leave the single-file launcher and the root-owned paired slices unchanged.

#### Scenario: Render two review copies at once

- **GIVEN** two readable videos and two new output paths
- **WHEN** the operator runs `mac-pro-x265-pair IN0 OUT0 IN1 OUT1`, optionally with `--main10`
- **THEN** both renders appear at the qualified dual-bank wall time
