## MODIFIED Requirements

### Requirement: Banked HEVC Main render

r[onix.britton-mac-pro.x265] The Mac Pro MUST expose an opt-in launcher that reads the first video stream's height and renders it to HEVC `fast` CRF 24 Matroska on a selectable performance bank, defaulting to CPUs 4–11 with `--bank 1` selecting 16–23, inside a 1024 uclamp floor. It MUST support 8-bit Main by default and 10-bit Main with `--main10`. Sources below 1440 lines MUST use a four-frame-thread pool and sources at or above 1440 lines MUST use eight frame threads. It MUST keep source-referenced quality and size within the qualified bounds, refuse unknown flags or banks, missing operands, unreadable input or missing height metadata, refuse an existing output, and leave stock FFmpeg and the paired HEVC slices unchanged.

#### Scenario: Render a review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher, optionally with `--main10` or `--bank 1`
- **THEN** a video-only HEVC Matroska render appears at the qualified clamped savings
