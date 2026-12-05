## MODIFIED Requirements

### Requirement: Banked SVT-AV1 render

r[onix.britton-mac-pro.av1] The Mac Pro MUST expose an opt-in launcher that renders the first video stream with SVT-AV1 preset 6 CRF 30 Main 8-bit Matroska on a selectable performance CPU set: CPUs 4-11 with `lp=4:pin=1` by default, CPUs 16-23 through `--bank 1`, or both performance clusters with `lp=8:pin=1` through `--bank wide`. It MUST match the banked output size and decoded frames, meet the measured bounds, refuse an existing output, and leave stock FFmpeg and the AV1 preview preset unchanged.

#### Scenario: Render a review copy

- **GIVEN** a readable local video and a new output path
- **WHEN** the operator runs the launcher with `--bank wide`
- **THEN** an identical-size Matroska render with the same decoded frames
  appears at the qualified wide-mode savings
