## MODIFIED Requirements

### Requirement: Bounded SquashFS restore

r[onix.britton-mac-pro.squashfs-restore] The Mac Pro MUST expose an opt-in restore that extracts a readable SquashFS image to a new directory on CPUs 4–11 with a 64 MiB decompression cache, strict errors and no progress output. It MUST default to eight processors and MUST accept `--jobs 1..8`. It MUST reproduce the image tree exactly for any supported count, refuse unknown flags, invalid counts, existing destinations and unreadable images, and leave stock `unsquashfs` unchanged.

#### Scenario: Restore a large image quickly

- **GIVEN** a readable image and a new destination
- **WHEN** the operator runs `mac-pro-squashfs-restore --jobs 8 IMAGE DIR`
- **THEN** the identical tree appears at the qualified eight-processor savings
