## ADDED Requirements

### Requirement: Offer disjoint performance-core placement for paired H.264 previews

r[onix.britton-mac-pro.avd-cpu-banks] The Mac Pro MUST let an operator request a disjoint eight-P-core bank per allocated decoder for the H.264 preset, without changing unflagged placement, allowed video devices, or preview output.

#### Scenario: Encode two previews concurrently with disjoint CPU banks

- **GIVEN** two supported, simultaneous H.264 preview jobs
- **WHEN** both operators select `--cpu-bank`
- **THEN** the workers run in disjoint CPU masks and meet the CPU-time and pair-completion gates with identical output

#### Scenario: Combine a CPU bank with private shader caching

- **GIVEN** a supported libplacebo graph and the H.264 preset
- **WHEN** the operator supplies `--cpu-bank` before `--shader-cache`
- **THEN** the launcher keeps the selected decoder, its CPU mask and its usual private shader cache
