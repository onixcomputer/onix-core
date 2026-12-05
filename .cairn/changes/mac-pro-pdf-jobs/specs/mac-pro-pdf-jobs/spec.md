## MODIFIED Requirements

### Requirement: Bounded PDF rasterization

r[onix.britton-mac-pro.pdf-png] The Mac Pro MUST expose an opt-in rasterizer that renders every page of a readable PDF to a 600-DPI sRGB PNG with the pinned mutool, netpbm and zlib-ng tools, rendering pages concurrently with a bounded worker pool. It MUST default to two concurrent pages and MUST accept `--jobs 1..8`. It MUST produce page images and total bytes identical to the paired shape for the same input, refuse unknown flags, invalid counts, a missing or unreadable file, and leave stock tools unchanged.

#### Scenario: Rasterize a long PDF quickly

- **GIVEN** a readable multi-page PDF
- **WHEN** the operator runs `mac-pro-pdf-png --jobs 8 FILE.pdf`
- **THEN** the same page PNGs appear in the same scratch directory at the qualified eight-job savings
