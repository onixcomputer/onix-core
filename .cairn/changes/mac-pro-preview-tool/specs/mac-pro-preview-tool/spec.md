## ADDED Requirements

### Requirement: The Mac Pro offers an opt-in hardware preview command

r[onix.britton-mac-pro.avd-preview] The Mac Pro MUST expose `ffmpeg-asahi` with libplacebo using the existing pinned FFmpeg base. It MUST retain the stock `ffmpeg` executable and existing device policy without starting any jobs or changing hardware defaults.

#### Scenario: Transcode a qualified clip to a preview

- **GIVEN** an authorized caller in either existing decoder slice and a 4K SDR VP9 Profile 0 fixture
- **WHEN** the caller explicitly selects the Apple decoder and Vulkan ICD and uses `ffmpeg-asahi` with libplacebo
- **THEN** libplacebo consumes the decoded frames without a CPU input download, the 1080p NV12 frames match the same GPU filter with uploaded input, and the resulting 1080p H.264 MP4 decodes without errors
- **AND** compared with a VA-API download and CPU scale to the same size, the scaling stage uses at least 30% less process CPU time per frame while retaining at least 95% of the throughput and at least 30 fps

#### Scenario: Activate the tool

- **GIVEN** the exact AArch64 closure passes native qualification
- **WHEN** Clan activates the Mac-only change from main
- **THEN** the stock media command, drivers, management path and prior boot payload remain intact.
