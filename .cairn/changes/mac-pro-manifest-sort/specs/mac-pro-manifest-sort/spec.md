## ADDED Requirements

### Requirement: Low-memory native NUL manifest sorting

r[onix.britton-mac-pro.manifest-sort] The Mac Pro MUST expose an opt-in native GNU sort launcher using byte collation, two workers on the first performance bank, and a 128 MiB initial sort buffer. It MUST preserve record bytes, duplicates and the stock byte ordering while meeting the measured resource bounds and leaving stock configuration unchanged.

#### Scenario: Sort a large local file inventory

- **GIVEN** one or more NUL-delimited manifests and adequate temporary space
- **WHEN** the operator runs the launcher
- **THEN** it emits the same sorted records as stock byte-order GNU sort
