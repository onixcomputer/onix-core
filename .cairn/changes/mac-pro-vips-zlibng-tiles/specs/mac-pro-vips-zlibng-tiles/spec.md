## ADDED Requirements

### Requirement: The tile launcher uses zlib-ng without changing pixels

r[onix.britton-mac-pro.tiff-png-tiles-zlibng] The Mac Pro `mac-pro-tiff-png-tiles` launcher MUST render a 16-bit DeepZoom PNG pyramid through the libvips driver with the zlib-ng compatibility library preloaded at compression level 2. It MUST produce byte-identical `.dzi` metadata and decoded tile pixels to the installed level-1 preset, at no larger total tile bytes, and at most 0.85x its wall time on a 4096x4096 fixture.

#### Scenario: 4096x4096 fixture

- **GIVEN** a 4096x4096 RGB TIFF and the installed level-1 preset as the baseline
- **WHEN** the operator renders the pyramid with the launcher
- **THEN** the .dzi metadata and decoded pixels match, the tile bytes are no larger,
  and the wall time is at most 0.85x
