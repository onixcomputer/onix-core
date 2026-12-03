## ADDED Requirements

### Requirement: Offer bounded large-JPEG thumbnails on the Mac Pro

r[onix.britton-mac-pro.jpeg-thumbnails] The Mac Pro MUST offer an opt-in local-file JPEG thumbnailer that uses reduced-resolution native decoding, preserves aspect ratio without enlarging the decoded image, and leaves other media workflows unchanged.

#### Scenario: Fit a high-resolution JPEG in the preview bound

- **GIVEN** a supported landscape or portrait camera JPEG
- **WHEN** the operator runs `mac-pro-jpeg-thumbnail` on the file
- **THEN** the command produces a JPEG inside 1024 × 1024 while meeting the measured quality, resource, and latency gates

#### Scenario: Reject missing or invalid input

- **GIVEN** a missing local file or a file that cannot decode as JPEG
- **WHEN** the operator requests a thumbnail
- **THEN** the command reports failure rather than a successful preview
