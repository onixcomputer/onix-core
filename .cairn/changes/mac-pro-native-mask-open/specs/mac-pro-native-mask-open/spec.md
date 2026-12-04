## ADDED Requirements

### Requirement: Opt-in native monochrome mask opening

r[onix.britton-mac-pro.native-mask-open] The Mac Pro MUST expose a native FFmpeg graph that performs an exact 3×3 opening on qualified 8-bit grayscale masks and mattes. The four-worker invocation MUST preserve geometry, frame count and presentation timestamps within the qualified performance and memory bounds, without changing video, GPU or host defaults.

#### Scenario: Clean isolated bright samples in a mask clip

- **GIVEN** a trusted 8-bit grayscale mask stream
- **WHEN** the operator applies the installed graph
- **THEN** the frames match separate 3×3 erosion and dilation and retain their order and timing
