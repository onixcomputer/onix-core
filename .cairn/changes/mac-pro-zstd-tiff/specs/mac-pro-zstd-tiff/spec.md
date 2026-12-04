## ADDED Requirements

### Requirement: Opt-in lossless Zstandard TIFF on the Mac Pro

r[onix.britton-mac-pro.zstd-tiff] The Mac Pro MUST expose the locked native TIFF repacker and a Zstandard level-3 preset for supported 16-bit RGB TIFF stills. It MUST preserve the qualified pixel and tag contract within the recorded performance bounds, without changing existing defaults or services.

#### Scenario: Repack a 16-bit RGB TIFF for a Zstandard-aware reader

- **GIVEN** a supported TIFF still and a fresh destination
- **WHEN** the operator repacks the still with the installed preset
- **THEN** decoding restores every original RGB sample and the measured layout and tags qualify
