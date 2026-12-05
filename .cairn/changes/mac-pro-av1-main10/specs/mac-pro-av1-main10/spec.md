## MODIFIED Requirements

### Requirement: Banked SVT-AV1 render

r[onix.britton-mac-pro.av1] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to SVT-AV1 `preset 6` CRF 30 Matroska on a selectable performance bank, defaulting to CPUs 4–11 with `--bank 1` selecting 16–23. It MUST write 8-bit 4:2:0 by default and, with `--main10`, 10-bit 4:2:0 pinned to four logical processors. It MUST keep source-referenced quality and size within the qualified bounds, refuse unknown flags or banks, unreadable input or an existing output, and leave stock FFmpeg and the paired AV1 preview slices unchanged.

#### Scenario: Render a 10-bit AV1 review copy

- **GIVEN** a readable 10-bit local video and a new output path
- **WHEN** the operator runs the launcher with `--main10`, optionally with `--bank 1`
- **THEN** a video-only AV1 Main10 Matroska render appears at the qualified resource savings
