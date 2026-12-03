## ADDED Requirements

### Requirement: Offer opt-in AV1 previews on the Mac Pro

r[onix.britton-mac-pro.av1-preview] The Mac Pro MUST offer opt-in video-only AV1 Matroska previews through the existing isolated AVD launcher, preserving the raw and H.264 modes, graphics drivers, device permissions and resource policy.

#### Scenario: Produce an AV1 preview

- **GIVEN** a supported input readable by the transient media user
- **WHEN** an authorized operator selects `--av1-preview` with the appropriate SDR preview filter
- **THEN** the launcher uses Apple hardware input decode and the GPU filter with the qualified CPU AV1 encoder, emits complete SDR video on stdout, and meets the measured time, size and quality gates
