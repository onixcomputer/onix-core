## ADDED Requirements

### Requirement: The Mac Pro offers opt-in VP9 PQ-to-SDR previews

r[onix.britton-mac-pro.avd-hdr-preview] The Mac Pro MUST expose a file-backed `ffmpeg-asahi` preset for correctly tagged 4K BT.2020 PQ VP9 Profile 2 input. It MUST use the existing AVD and Honeykrisp path without an intermediate CPU copy and MUST NOT change firmware, drivers, decoder placement, executable defaults, or permissions.

#### Scenario: Render a 1080p SDR preview

- **GIVEN** an authorized caller in either decoder slice and a 16:9, 10-bit, 4:2:0 BT.2020 PQ VP9 fixture
- **WHEN** the caller selects the Apple decoder and Vulkan ICD and reads the PQ-to-BT.709 filter file with `ffmpeg-asahi`
- **THEN** hardware P010 decode matches software decode and scaled frames match the same GPU filter with uploaded input
- **AND** stock FFmpeg decodes the resulting 1080p H.264 MP4 with BT.709 color metadata and no inherited HDR mastering or content-light metadata
- **AND** the decode-and-filter path clears 30 fps, using at least 30% less process CPU time per frame than VA-API decode and CPU tone mapping to the same dimensions.
