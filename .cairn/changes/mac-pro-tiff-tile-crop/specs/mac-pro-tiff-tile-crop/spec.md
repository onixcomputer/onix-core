## ADDED Requirements

### Requirement: Opt-in TIFF tile-region reads on the Mac Pro

r[onix.britton-mac-pro.tiff-tile-crop] The Mac Pro MUST expose an opt-in native random-access TIFF crop preset. On the qualified TIFFs it MUST match the requested 16-bit samples and the tested output tags while meeting the measured NVMe, time and memory bounds. The workflow MUST preserve the source and leave existing TIFF tool and host defaults unchanged.

#### Scenario: Crop a small region across tile boundaries

- **GIVEN** a trusted single-page tiled TIFF and an in-bounds region
- **WHEN** the operator crops it using the preset and a fresh output path
- **THEN** the crop contains the exact source samples and dimensions without reading the entire TIFF
