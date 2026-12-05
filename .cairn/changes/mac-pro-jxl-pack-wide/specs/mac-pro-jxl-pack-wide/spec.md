## MODIFIED Requirements

### Requirement: Banked JPEG XL

r[onix.britton-mac-pro.jpeg-xl] The Mac Pro MUST expose an opt-in pack and restore pair that turns a readable JPEG into a lossless JPEG XL archive on a selectable performance CPU set, defaulting to CPUs 4-11 with `--bank 1` selecting 16-23 and `wide` selecting both clusters. Pack MUST use eight worker threads at effort 4 on one bank, or sixteen threads on both clusters; restore MUST reconstruct the original JPEG bytes with sixteen decode threads. It MUST refuse unknown selectors, missing or non-JPEG inputs, and archives without reconstructible JPEG bytes, and leave stock `cjxl` and `djxl` unchanged.

#### Scenario: Restore an archived JPEG quickly

- **GIVEN** a lossless JXL archive made by the pack path
- **WHEN** the operator runs `mac-pro-jpeg-xl restore < archive.jxl`
- **THEN** the original JPEG appears at the qualified sixteen-thread latency
