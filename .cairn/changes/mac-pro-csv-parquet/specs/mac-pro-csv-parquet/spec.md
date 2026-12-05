## ADDED Requirements

### Requirement: Bounded ordered CSV-to-Parquet conversion

r[onix.britton-mac-pro.csv-parquet] The Mac Pro MUST expose an opt-in DuckDB init file with eight worker threads, retained insertion order and bounded spill-free memory for typed CSV-to-Parquet conversion. The qualified plain and gzip inputs MUST preserve all values and row order at the measured resource bounds. Existing DuckDB presets and system defaults MUST remain unchanged.

#### Scenario: Stage a typed export for local analytics

- **GIVEN** trusted local CSV files in order, a matching schema and a fresh destination
- **WHEN** the operator runs the ordered COPY with the Mac preset
- **THEN** the destination contains the same rows and values in input order
