## ADDED Requirements

### Requirement: Opt-in ordered Parquet for narrow cold ranges

r[onix.britton-mac-pro.parquet-cold-ranges] The Mac Pro MUST expose an opt-in writer for ordered 16,384-row Zstandard Parquet groups and a two-worker reader for repeated ranges on immutable files. Together they MUST preserve qualified row values and range results, meet physical-read, time and size bounds, and leave source archives, existing commands and host defaults unchanged.

#### Scenario: Repack and query a narrow ordered range

- **GIVEN** trusted local records with a unique integer event key and a fresh destination
- **WHEN** the operator writes using the preset and queries a small event-key range
- **THEN** the result matches the original rows while reading fewer bytes from the cold NVMe fixture
