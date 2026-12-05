## ADDED Requirements

### Requirement: Paired lossless AVIF

r[onix.britton-mac-pro.avif-pair] The Mac Pro MUST expose an opt-in launcher that encodes two PNGs concurrently to lossless AVIF, the first on CPUs 4–11 and the second on 16–23, with eight pinned aom workers per job, 8-bit YUV444 by default and 10-bit with `--depth 10`. It MUST produce byte-identical outputs to the serial launcher, refuse wrong operand counts, unknown flags, unknown depths, unreadable inputs, existing outputs and colliding outputs, cancel the sibling when one job fails, and leave the single-file launcher and stock `avifenc` unchanged.

#### Scenario: Encode two stills at once

- **GIVEN** two readable PNGs and two new output paths
- **WHEN** the operator runs `mac-pro-avif-pair IN0 OUT0 IN1 OUT1`, optionally with `--depth 10`
- **THEN** both lossless AVIF files appear at the qualified dual-bank wall time
