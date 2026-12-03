## ADDED Requirements

### Requirement: Offer disjoint CPU banks for paired AV1 previews

r[onix.britton-mac-pro.av1-cpu-banks] The Mac Pro MUST accept `--cpu-bank` on the AV1 preview preset, select its existing performance-core mask from the assigned decoder slot, and preserve unflagged placement, encoder parameters and video output.

#### Scenario: Encode simultaneous AV1 previews

- **GIVEN** two supported input streams and their GPU filters
- **WHEN** both commands select `--cpu-bank --av1-preview`
- **THEN** the jobs use disjoint masks while meeting the measured CPU and elapsed gates with unchanged video and decoded frame digests

#### Scenario: Reuse a private shader cache during banked encoding

- **GIVEN** a supported libplacebo-led filter graph
- **WHEN** the operator combines `--cpu-bank`, `--shader-cache` and `--av1-preview`
- **THEN** the same allocated slot governs the decoder, CPU mask and private shader cache
