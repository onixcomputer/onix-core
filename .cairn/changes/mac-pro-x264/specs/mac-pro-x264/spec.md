## ADDED Requirements

### Requirement: Banked fast H.264 render

r[onix.britton-mac-pro.x264] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to H.264 `veryfast` CRF 23 8-bit 4:2:0 Matroska while pinned to the first performance bank. It MUST meet the measured elapsed, CPU and memory bounds, keep decoded quality within the qualified floor of stock, refuse an existing output, and leave stock FFmpeg unchanged.

#### Scenario: Render a fast review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher
- **THEN** a video-only Matroska render appears with stock-level quality at the qualified resource savings
