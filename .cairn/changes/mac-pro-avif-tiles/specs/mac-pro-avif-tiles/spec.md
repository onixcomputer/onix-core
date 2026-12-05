## MODIFIED Requirements

### Requirement: Banked lossless AVIF

r[onix.britton-mac-pro.avif] The Mac Pro MUST expose an opt-in launcher that encodes a PNG to lossless AVIF on a selectable performance bank with eight pinned aom workers and a 4-row × 2-column tile layout, defaulting to CPUs 4–11 with `--bank 1` selecting 16–23. It MUST encode 8-bit YUV444 by default and 16-bit sources at 10-bit YUV444 with `--depth 10`, refusing unknown depths or banks, unreadable input and an existing output, and leaving stock `avifenc` and other presets unchanged.

#### Scenario: Encode a 4K still

- **GIVEN** a readable PNG and a new output path
- **WHEN** the operator runs `mac-pro-avif` or `mac-pro-avif-pair`
- **THEN** the same lossless AVIF appears at the four-row tile savings
