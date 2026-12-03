## ADDED Requirements

### Requirement: Provide a bounded H.264 preview encoder mode

r[onix.britton-mac-pro.h264-preview-budget] The Mac Pro MUST expose an opt-in `mac-pro-avd-run --h264-preview` mode for streaming fragmented MP4 with libx264 veryfast, CRF 23, and 12 encoder threads. It MUST NOT change passthrough encoding, AVD scheduling, or graphics permissions.

#### Scenario: Lower-memory dual preview

- **GIVEN** two 4K SDR VP9 previews use the physical Apple decoders and the qualified GPU filter
- **WHEN** the operator selects the H.264 thread budget for both outputs
- **THEN** FFmpeg produces complete 1080p BT.709 previews with lower peak per-process memory and retains the qualified throughput and quality margins
