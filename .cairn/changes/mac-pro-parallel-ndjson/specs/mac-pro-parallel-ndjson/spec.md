## ADDED Requirements

### Requirement: Opt-in parallel NDJSON reports on the Mac Pro

r[onix.britton-mac-pro.parallel-ndjson] The Mac Pro MUST expose a two-worker DuckDB initializer for opt-in typed local NDJSON reports. It MUST meet the qualified time and memory bounds without changing the inputs, existing tools or host defaults. The qualified query MUST produce the exact ordered counts and integer sums and reject malformed JSON rather than silently skipping it.

#### Scenario: Summarize local NDJSON shards

- **GIVEN** trusted newline-delimited records with a declared integer schema
- **WHEN** the operator applies the installed initializer and runs the ordered report
- **THEN** counts and integer sums match the full streaming reduction, while operating within the qualified worker and memory budget
