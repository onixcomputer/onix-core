## MODIFIED Requirements

### Requirement: Banked SVT-AV1 render

r[onix.britton-mac-pro.av1] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to SVT-AV1 `preset 6` CRF 30 Matroska on a selectable performance bank, defaulting to CPUs 4–11 with `--bank 1` selecting 16–23, inside a 1024 uclamp floor. It MUST write 8-bit 4:2:0 by default and, with `--main10`, 10-bit 4:2:0, pinning four SVT workers with `pin=1` on both paths. It MUST keep source-referenced quality and size within the qualified bounds, refuse unknown flags or banks, unreadable input or an existing output, and leave stock FFmpeg and the paired AV1 preview slices unchanged.

#### Scenario: Render an AV1 review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher or `--bank 1`, optionally with `--main10`
- **THEN** a video-only AV1 Matroska render appears at the qualified clamped savings
