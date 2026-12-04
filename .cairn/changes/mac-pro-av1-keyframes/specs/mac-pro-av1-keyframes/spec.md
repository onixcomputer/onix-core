## ADDED Requirements

### Requirement: Opt-in native AV1 keyframe extraction

r[onix.britton-mac-pro.av1-keyframes] The Mac Pro MUST provide input options for keyframe-only native dav1d decode without changing default decoding or existing preview recipes. The qualified path MUST match the emitted keyframes, timing, pixel data and tags of the reference within the measured time and resource bounds.

#### Scenario: Index only keyframes in a local AV1 clip

- **GIVEN** a trusted local single-video AV1 clip with the qualified keyframe layout
- **WHEN** an operator uses the explicit preset before the input
- **THEN** only keyframes are emitted and every keyframe matches the reference within the recorded bounds
