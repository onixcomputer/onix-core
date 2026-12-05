## ADDED Requirements

### Requirement: Clamped JPEG XL paths

r[onix.britton-mac-pro.jxl-clamp] The Mac Pro MUST run the banked JPEG XL pack and restore launcher and the paired packer under a 1024 uclamp floor while keeping their effort, worker counts, bank selection, output bytes and validation unchanged.

#### Scenario: Pack and restore under the clamp

- **GIVEN** a readable JPEG or a lossless JXL archive
- **WHEN** the operator runs the JXL pack, restore or pair launcher
- **THEN** the same bytes appear at the clamped wall and CPU
