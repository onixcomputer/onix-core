## Why

The x265 launcher sends every source below 2160 lines through the four-frame-thread pool chosen for 1080p. Measured at 1440p, that shape costs 22–23% wall time against eight frame threads in both 8-bit and 10-bit, and 1440p was never part of the original 1080p-versus-4K comparison.

## What Changes

- Move the split from 2160 to 1440 lines so 1440p and taller use eight frame threads and shorter frames keep the four-frame-thread pool.
- Nothing else changes: format flags, banks, validation and the CRF 24 preset stay as qualified.

## Impact

- Affected spec: banked HEVC Main render.
- 1080p and 4K behavior is unchanged; 1440p gains the large-frame shape.
