## ADDED Requirements

### Requirement: Opt-in CPU banks for two native completions

r[onix.britton-mac-pro.llama-cpu-banks] The Mac Pro MUST expose the locked native completion CLI and CPU-only options for two independent eight-thread jobs. The qualified placement MUST preserve both outputs against matched serial runs within the measured wall time, CPU and RSS bounds, without starting a service or changing defaults.

#### Scenario: Complete two local prompts on separate core banks

- **GIVEN** a supported local GGUF, independent prompts and both Avalanche core banks
- **WHEN** the operator runs the documented pair with identical per-job inference settings
- **THEN** both outputs match their serial controls and the pair meets the recorded bounds
