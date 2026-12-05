## MODIFIED Requirements

### Requirement: Banked lossless AVIF encode

r[onix.britton-mac-pro.avif] The Mac Pro MUST expose an opt-in launcher that encodes the qualified lossless AVIF settings with eight aom jobs on a selectable performance bank, defaulting to CPUs 4-11 with CPUs 16-23 through `--bank 1` and both clusters with sixteen jobs through `--bank wide`. It MUST produce bytes identical across the banked and wide modes, meet the measured bounds, and leave the existing presets and encoder link unchanged.

#### Scenario: Encode a lossless AVIF

- **GIVEN** a readable PNG and a new output path
- **WHEN** the operator runs the launcher with `--bank wide`
- **THEN** an AVIF identical to the banked preset appears at the qualified
  wide-mode savings
