## MODIFIED Requirements

### Requirement: Ordered JSON reporting

r[onix.britton-mac-pro.json-batch] The Mac Pro MUST expose an opt-in reporter that runs one jq program over many JSON documents in contiguous lanes on a selectable performance CPU set: the first bank (CPUs 4-11) with `--lanes 1..8` by default, the second bank through `--bank 1`, or both performance clusters through `--bank wide` with `--lanes 1..16` (sixteen by default in wide mode). It MUST produce byte-identical ordered output for any accepted lane count and bank, refuse unknown flags, invalid lane counts, a missing program or unreadable inputs, and leave stock `jq` unchanged.

#### Scenario: Report many documents

- **GIVEN** a jq program and a list of readable JSON documents
- **WHEN** the operator runs the reporter with `--bank wide`
- **THEN** the compact results appear in input order at the qualified
  wide-mode savings
