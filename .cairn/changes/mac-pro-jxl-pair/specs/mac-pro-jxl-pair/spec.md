## ADDED Requirements

### Requirement: Paired JPEG XL pack

r[onix.britton-mac-pro.jpeg-xl-pair] The Mac Pro MUST expose an opt-in launcher that packs two local JPEGs concurrently into lossless JPEG XL archives, the first on CPUs 4–11 and the second on 16–23, using eight cjxl workers at effort 4 with lossless JPEG reconstruction. It MUST produce archives byte-identical to the serial pack path, refuse wrong operand counts, unknown flags, unreadable or non-JPEG inputs, existing outputs and colliding outputs, cancel the sibling when one job fails, and leave the single pack/restore launcher untouched.

#### Scenario: Archive two photos at once

- **GIVEN** two readable JPEGs and two new output paths
- **WHEN** the operator runs `mac-pro-jpeg-xl-pair IN0.jpg OUT0.jxl IN1.jpg OUT1.jxl`
- **THEN** both lossless archives appear at the qualified dual-bank wall time
