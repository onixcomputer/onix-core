## ADDED Requirements

### Requirement: Clamped JPEG thumbnails

r[onix.britton-mac-pro.thumb-clamp] The Mac Pro MUST run its JPEG thumbnail preset under a 1024 uclamp floor while keeping the 1024-pixel scale, lowres decode, quality and input validation unchanged.

#### Scenario: Thumbnail a large JPEG

- **GIVEN** a readable JPEG
- **WHEN** the operator runs `mac-pro-jpeg-thumbnail PHOTO.jpg`
- **THEN** the same preview JPEG appears at the clamped latency
