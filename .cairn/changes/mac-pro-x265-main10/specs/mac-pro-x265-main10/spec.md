## MODIFIED Requirements

### Requirement: Banked HEVC Main render

r[onix.britton-mac-pro.x265] The Mac Pro MUST expose an opt-in launcher that reads the first video stream's height and renders it to HEVC `fast` CRF 24 Matroska on a selectable performance bank, defaulting to CPUs 4–11 with `--bank 1` selecting 16–23. It MUST support 8-bit Main by default and 10-bit Main with `--main10`. Sources below 2160 lines MUST use a four-frame-thread pool and sources at or above 2160 lines MUST use eight frame threads. It MUST keep source-referenced quality and size within the qualified bounds, refuse unknown flags or banks, missing operands, unreadable input or missing height metadata, refuse an existing output, and leave stock FFmpeg and the paired HEVC slices unchanged.

#### Scenario: Render a 10-bit review copy

- **GIVEN** a readable 10-bit local video and a new output path
- **WHEN** the operator runs the launcher with `--main10`, optionally with `--bank 1`
- **THEN** a video-only HEVC Main10 Matroska render appears at the qualified resource savings
