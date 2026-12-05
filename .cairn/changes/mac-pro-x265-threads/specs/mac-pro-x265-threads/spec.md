## MODIFIED Requirements

### Requirement: Banked HEVC Main render

r[onix.britton-mac-pro.x265] The Mac Pro MUST expose an opt-in launcher that reads the first video stream's height and renders it to HEVC Main 8-bit `fast` CRF 24 4:2:0 Matroska on the first performance bank. Sources below 2160 lines MUST use a four-frame-thread pool and sources at or above 2160 lines MUST use eight frame threads, each with the measured bounds. The launcher MUST keep source-referenced quality within the qualified floor of the previous launcher, refuse unreadable input or missing height metadata, refuse an existing output, and leave stock FFmpeg and the paired HEVC slices unchanged.

#### Scenario: Render an HEVC review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher
- **THEN** a video-only HEVC Main Matroska render appears using the branch qualified for its height at the measured resource savings
