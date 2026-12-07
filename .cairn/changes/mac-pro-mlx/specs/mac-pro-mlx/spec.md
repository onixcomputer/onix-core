## ADDED Requirements

### Requirement: MLX computations use the Mac Pro Apple GPU

r[onix.britton-mac-pro.mlx-vulkan] The Mac Pro MUST provide a hash-pinned MLX Python runtime that executes through Honeykrisp Vulkan on the Apple M2 Ultra. CPU or software Vulkan execution MUST NOT count as acceptance. Installing MLX MUST leave the active system and management route unchanged.

#### Scenario: Run a computation on the live Mac

- **GIVEN** the existing Asahi render node and Honeykrisp ICD are available
- **WHEN** the pinned runtime evaluates MLX operations on an explicit GPU stream
- **THEN** the runtime identifies the Apple M2 Ultra and its results match an independent reference
- **AND** the separate MLX profile is usable without switching the system generation
