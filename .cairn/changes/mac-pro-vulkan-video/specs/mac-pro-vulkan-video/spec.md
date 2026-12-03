## ADDED Requirements

### Requirement: The Mac Pro imports decoded NV12 into hardware Vulkan without corrupting chroma

r[onix.britton-mac-pro.avd-vulkan-import] The Mac Pro MUST honor the explicit plane offsets when Honeykrisp imports a linear NV12 DMA-BUF from the existing Asahi VA-API decoder. Support MUST remain opt-in and MUST NOT change the kernel, the VA-API driver, the installed FFmpeg, or device permissions.

#### Scenario: Import a hardware-decoded stream

- **GIVEN** an authorized caller in either existing AVD slice and a qualified 4K VP9 Profile 0 fixture
- **WHEN** FFmpeg maps VA-API frames through DRM PRIME into Vulkan with direct mapping and selects the Apple GPU
- **THEN** the readback matches every software-decoded NV12 frame, including both chroma channels, without a software fallback.

#### Scenario: Activate the backport

- **GIVEN** the patched Mesa passed isolated qualification and the exact system passed native prebuild
- **WHEN** Clan activates the Mac-only configuration from main
- **THEN** the existing decoder slices and GPU compute remain usable, and the kernel, initrd, management path, and previous boot payload remain intact.
