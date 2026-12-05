## ADDED Requirements

### Requirement: Paired AV1 renders

r[onix.britton-mac-pro.av1-pair] The Mac Pro MUST expose an opt-in launcher that renders two local videos concurrently to AV1 `preset 6` CRF 30 Matroska, the first on CPUs 4–11 and the second on 16–23, with four pinned SVT workers per job at 8-bit by default and 10-bit with `--main10`. It MUST keep each output within the qualified size and quality of its serial render, refuse wrong operand counts, unknown flags, unreadable inputs, existing outputs and colliding outputs, cancel the sibling when one job fails, and leave the single-file launcher and stock FFmpeg unchanged.

#### Scenario: Render two AV1 copies at once

- **GIVEN** two readable videos and two new output paths
- **WHEN** the operator runs `mac-pro-av1-pair IN0 OUT0 IN1 OUT1`, optionally with `--main10`
- **THEN** both renders appear at the qualified dual-bank wall time
