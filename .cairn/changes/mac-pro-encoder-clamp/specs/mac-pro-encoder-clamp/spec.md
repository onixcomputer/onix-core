## ADDED Requirements

### Requirement: Clamped encoder floors

r[onix.britton-mac-pro.encoder-clamp] The Mac Pro MUST run the banked H.264, lossless AVIF and paired lossless AVIF launchers under a 1024 uclamp utilization floor inside their bank pins. It MUST keep their presets, depths, lossless flags, output bytes and validation exactly as previously qualified, and MUST leave the background wrapper and unrelated launchers unchanged.

#### Scenario: Encode under the clamp

- **GIVEN** a readable source and a new output path
- **WHEN** the operator runs `mac-pro-x264`, `mac-pro-avif` or `mac-pro-avif-pair`
- **THEN** the same output bytes appear at the clamped wall and CPU
