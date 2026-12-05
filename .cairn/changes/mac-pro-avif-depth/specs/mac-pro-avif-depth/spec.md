## MODIFIED Requirements

### Requirement: Banked lossless AVIF

r[onix.britton-mac-pro.avif] The Mac Pro MUST expose an opt-in launcher that encodes a PNG to lossless AVIF on a selectable performance bank with eight pinned aom workers, defaulting to CPUs 4–11 with `--bank 1` selecting 16–23. It MUST encode 8-bit YUV444 by default and, with `--depth 10`, 16-bit sources at 10-bit YUV444, refusing unknown depths or banks, unreadable input and an existing output, and leaving stock `avifenc` and other presets unchanged.

#### Scenario: Preserve 10-bit stills

- **GIVEN** a readable 16-bit PNG and a new output path
- **WHEN** the operator runs `mac-pro-avif --depth 10 INPUT.png OUTPUT.avif`
- **THEN** a lossless 10-bit YUV444 AVIF appears at the qualified resource cost and its decoded depth is 10
