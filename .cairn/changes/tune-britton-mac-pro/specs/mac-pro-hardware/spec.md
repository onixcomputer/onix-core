## ADDED Requirements

### Requirement: Headless applications can use the Apple GPU

r[onix.britton-mac-pro.hardware-gpu] The Mac Pro MUST expose the pinned Mesa Asahi graphics drivers without a display server.

#### Scenario: Enumerate the physical GPU

- **GIVEN** the Mac Pro boots with the Asahi DRM render node
- **WHEN** an application queries Vulkan without a desktop session
- **THEN** it can open the M2 Ultra GPU through Mesa's Honeykrisp driver rather than requiring software rendering

### Requirement: Compressed swap is bounded and stays in RAM

r[onix.britton-mac-pro.hardware-swap] The Mac Pro MUST provide one LZ4 zram swap device with a logical capacity of at most 32 GiB and no backing disk.

#### Scenario: Inspect the active swap device after a Clan update

- **GIVEN** the Mac Pro is running an Asahi kernel with zram and LZ4 support
- **WHEN** Clan activates the tuned generation
- **THEN** `/dev/zram0` is active as swap with LZ4 compression and no writeback device

### Requirement: Local Nix builds have a bounded concurrency budget

r[onix.britton-mac-pro.hardware-builds] The Mac Pro MUST default to six local Nix jobs and three requested cores per job, retaining sandboxing.

#### Scenario: Start a Nix client after a Clan update

- **GIVEN** the tuned generation is active
- **WHEN** Nix reads the tuned generation's configuration
- **THEN** it reports `max-jobs = 6`, `cores = 3`, and `sandbox = true`
