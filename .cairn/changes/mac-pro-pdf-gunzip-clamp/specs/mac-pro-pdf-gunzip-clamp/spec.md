## ADDED Requirements

### Requirement: Clamped PDF and gunzip presets

r[onix.britton-mac-pro.pdf-gunzip-clamp] The Mac Pro MUST run the PDF rasterizer and the parallel gunzip under a 1024 uclamp floor, keeping their page pools, worker counts, outputs and validation exactly as previously qualified.

#### Scenario: Rasterize and restore under the clamp

- **GIVEN** a readable PDF and a readable gzip file
- **WHEN** the operator runs `mac-pro-pdf-png` or `mac-pro-gunzip-parallel`
- **THEN** the same pages and bytes appear at the clamped wall and CPU
