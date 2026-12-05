## MODIFIED Requirements

### Requirement: Bounded SquashFS restore

r[onix.britton-mac-pro.squashfs-restore] The Mac Pro MUST expose an opt-in restore that extracts a readable SquashFS image to a new directory on the performance clusters (CPUs 4-11 and 16-23) with a 64 MiB decompression cache, strict errors and no progress output. It MUST default to sixteen processors and MUST accept `--jobs 1..16`. It MUST reproduce the image tree exactly for any supported count, refuse unknown flags, invalid counts, existing destinations and unreadable images, and leave stock `unsquashfs` unchanged.

#### Scenario: Restore a large image quickly

- **GIVEN** a readable image and a new destination
- **WHEN** the operator runs `mac-pro-squashfs-restore IMAGE DIR`
- **THEN** the identical tree appears at the qualified sixteen-processor savings
