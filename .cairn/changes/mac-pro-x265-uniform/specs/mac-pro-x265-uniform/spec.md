## MODIFIED Requirements

### Requirement: Banked HEVC Main render

r[onix.britton-mac-pro.x265] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to HEVC `fast` CRF 24 Matroska on a selectable performance bank, defaulting to CPUs 4–11 with `--bank 1` selecting 16–23, inside a 1024 uclamp floor. It MUST support 8-bit Main by default and 10-bit Main with `--main10` and MUST use eight frame threads at every height. It MUST keep source-referenced quality and size within the qualified bounds, refuse unknown flags or banks, missing operands, unreadable input or an existing output, and leave stock FFmpeg and the paired HEVC slices unchanged.

#### Scenario: Render a small review copy

- **GIVEN** a readable 1080p or 1200p video and a new output path
- **WHEN** the operator runs the launcher, optionally with `--main10` or `--bank 1`
- **THEN** a video-only HEVC Matroska render appears at the uniform eight-thread savings
