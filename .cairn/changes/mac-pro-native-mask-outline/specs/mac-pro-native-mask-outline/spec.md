## ADDED Requirements

### Requirement: Opt-in native grayscale mask outlines

r[onix.britton-mac-pro.native-mask-outline] The Mac Pro MUST expose an opt-in native FFmpeg graph for the full 3×3 morphological gradient on qualified 8-bit grayscale masks. It MUST match the separate maximum-minus-minimum workflow, retain frame geometry and timing, and meet the qualified CPU, elapsed and memory bounds without changing existing presets or defaults.

#### Scenario: Compute the local outline of a mask clip

- **GIVEN** a trusted 8-bit grayscale mask stream
- **WHEN** the operator runs the installed outline graph
- **THEN** each output sample equals the 3×3 neighborhood maximum minus minimum and frames retain their timestamps
