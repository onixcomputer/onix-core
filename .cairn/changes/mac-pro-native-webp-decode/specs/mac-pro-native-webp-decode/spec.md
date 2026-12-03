## ADDED Requirements

### Requirement: Opt-in native lossless WebP decode on the Mac Pro

r[onix.britton-mac-pro.native-webp-decode] The Mac Pro MUST expose the locked native libwebp decoder at `/etc/mac-pro-dwebp` without replacing the existing profile commands or changing system policy. For qualified lossless stills with alpha, native decoding MUST reproduce the full encoded RGBA plane within the recorded throughput, CPU and memory bounds.

#### Scenario: Decode a lossless still with hidden RGB

- **GIVEN** a supported lossless WebP still with nonzero RGB at alpha zero
- **WHEN** the operator decodes it to a new PAM with the installed decoder
- **THEN** dimensions, alpha and every RGB sample match the encoded pixels
