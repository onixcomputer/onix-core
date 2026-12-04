## ADDED Requirements

### Requirement: Restore the qualified DuckDB configuration after the Parquet trial

r[onix.britton-mac-pro.parquet-cold-ranges] The Mac Pro MUST withdraw both trial presets after the live timing gates fail. Restore the exact pretrial system closure without changing the installed DuckDB, existing presets, NVMe policy or management paths.

#### Scenario: Complete a rejected Parquet trial

- **GIVEN** a candidate that lowers physical reads but misses a live timing gate
- **WHEN** the known-good closure is restored from main through Clan
- **THEN** both trial presets are absent and the prior runtime and recovery controls remain intact
