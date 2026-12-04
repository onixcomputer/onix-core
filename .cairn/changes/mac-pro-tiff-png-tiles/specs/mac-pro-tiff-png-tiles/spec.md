## ADDED Requirements

### Requirement: Opt-in full-resolution TIFF tile export

r[onix.britton-mac-pro.tiff-png-tiles] The Mac Pro MUST offer an opt-in sixteen-worker native preset that exports a full-resolution grid of 16-bit PNG tiles from the qualified tiled TIFFs. It MUST preserve every sample and grid position, stay within the measured time, CPU, memory and size bounds, and leave the source and existing crop and host defaults unchanged.

#### Scenario: Export an entire tiled TIFF

- **GIVEN** a trusted single-page tiled TIFF and a fresh output directory
- **WHEN** the operator runs the full-resolution export preset
- **THEN** every 512-pixel region has an exact PNG tile, including blank regions and clipped edge dimensions
