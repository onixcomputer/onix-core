## ADDED Requirements

### Requirement: Opt-in RAM-backed repeat reports from local Parquet

r[onix.britton-mac-pro.parallel-parquet] The Mac Pro MUST expose the locked native DuckDB CLI and an explicit twelve-worker initialization file for repeated local range reports. The documented temporary-table recipe MUST meet the elapsed and CPU bounds including initial materialization, respect the memory budget, and return identical ordered results. It MUST NOT rewrite source data or change the system profile, trust configuration or services.

#### Scenario: Repeat reports over two fixed Parquet sources

- **GIVEN** two independent local Parquet snapshots and queries filtered on known sort keys
- **WHEN** each CLI instance materializes a temporary ordered table with the supplied initialization file and runs the report batch in one process
- **THEN** every grouped result matches the direct-scan controls within the qualified end-to-end bounds, without automatic extension downloads or persisted database files
