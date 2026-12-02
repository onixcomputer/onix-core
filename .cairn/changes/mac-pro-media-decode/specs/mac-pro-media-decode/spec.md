## ADDED Requirements

### Requirement: The Mac Pro exposes explicit headless hardware decode

r[onix.britton-mac-pro.media-decode] The Mac Pro MUST provide FFmpeg and `vainfo` in its system profile against the existing Asahi VA-API driver. Hardware decode MUST remain opt-in. The profile change MUST NOT add a service or grant device access to any user.

#### Scenario: Decode a supported VP9 stream

- **GIVEN** an existing authorized media job and a qualified VP9 Profile 0 fixture
- **WHEN** the caller requests VA-API output on the physical renderer
- **THEN** the installed tools identify the Asahi backend and emit hardware surfaces with no software fallback
- **AND** downloaded NV12 frames match software bytes and the 4K decode-only arm clears 30 fps and 30% lower CPU time per frame

#### Scenario: Switch without changing hardware policy

- **GIVEN** a verified media-tool profile
- **WHEN** Clan activates the new generation from main
- **THEN** the kernel, initrd, SSH policy, management paths and previous boot slot remain intact
