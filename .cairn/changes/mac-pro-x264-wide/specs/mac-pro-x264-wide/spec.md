## MODIFIED Requirements

### Requirement: Banked fast H.264 render

r[onix.britton-mac-pro.x264] The Mac Pro MUST expose an opt-in launcher that renders the first video stream to H.264 `veryfast` CRF 23 8-bit 4:2:0 Matroska on a selectable performance CPU set: CPUs 4-11 by default, CPUs 16-23 through `--bank 1`, or both performance clusters through `--bank wide`. It MUST meet the measured bounds, keep decoded quality within the qualified floor, refuse an existing output, and leave stock FFmpeg unchanged.

#### Scenario: Render a fast review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher with `--bank wide`
- **THEN** a video-only Matroska render appears at the qualified wide-mode
  savings with decoded quality no lower than the banked preset
