## ADDED Requirements

### Requirement: Banked SVT-AV1 render

r[onix.britton-mac-pro.av1] The Mac Pro MUST expose an opt-in launcher that renders the first video stream with SVT-AV1 preset 6 CRF 30 Main 8-bit Matroska pinned to the first performance bank. It MUST match stock output size and source-referenced quality, meet the measured elapsed, CPU and memory bounds, refuse an existing output, and leave stock FFmpeg and the AV1 preview preset unchanged.

#### Scenario: Render an AV1 review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher
- **THEN** a video-only AV1 Matroska render appears with stock output bytes at the qualified resource savings
