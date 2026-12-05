## MODIFIED Requirements

### Requirement: Three-lane JSON reporting

r[onix.britton-mac-pro.json-batch] The Mac Pro MUST expose an opt-in reporter that runs one jq program over many JSON documents in contiguous performance-bank lanes and concatenates the lane outputs in input order. It MUST default to three pinned lanes and MUST accept `--lanes 1..8` for opt-in throughput. It MUST produce byte-identical ordered output for any lane count, refuse unknown flags, invalid lane counts, a missing program or unreadable inputs, and leave stock `jq` unchanged.

#### Scenario: Report a large document set quickly

- **GIVEN** a jq program and many readable JSON documents
- **WHEN** the operator runs `mac-pro-json-batch --lanes 6 PROGRAM.jq FILES...`
- **THEN** the same ordered report appears at the qualified six-lane savings
