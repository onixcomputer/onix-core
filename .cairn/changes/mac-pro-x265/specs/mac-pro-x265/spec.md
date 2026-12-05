## ADDED Requirements

### Requirement: Banked HEVC Main render

r[onix.britton-mac-pro.x265] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to HEVC Main 8-bit `fast` CRF 24 4:2:0 Matroska with eight threads on the first performance bank. It MUST meet the measured elapsed, CPU and memory bounds, keep source-referenced quality within the qualified floor of stock, refuse an existing output, and leave stock FFmpeg and the paired HEVC slices unchanged.

#### Scenario: Render an HEVC review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher
- **THEN** a video-only HEVC Main Matroska render appears with stock-level quality at the qualified resource savings
