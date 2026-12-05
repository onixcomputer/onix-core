## ADDED Requirements

### Requirement: Banked lossless AVIF encode

r[onix.britton-mac-pro.avif] The Mac Pro MUST expose an opt-in launcher that encodes the qualified lossless AVIF settings with eight aom jobs on the first performance bank. It MUST produce bytes identical to the installed preset, meet the measured elapsed, CPU and memory bounds, and leave the existing preset and encoder link unchanged.

#### Scenario: Encode a lossless still faster

- **GIVEN** an 8-bit sRGB RGBA PNG and a new output path
- **WHEN** the operator runs the launcher
- **THEN** a bit-identical lossless AVIF appears at the qualified speedup
