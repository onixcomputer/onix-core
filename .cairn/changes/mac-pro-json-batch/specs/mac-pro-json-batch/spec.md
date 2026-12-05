## ADDED Requirements

### Requirement: Ordered three-lane JSON reporting

r[onix.britton-mac-pro.json-batch] The Mac Pro MUST expose an opt-in reporter that runs a jq program over independent JSON documents in three contiguous lanes on the first performance bank. It MUST emit compact results in input order, publish nothing when any lane fails, and meet the measured resource bounds without changing stock jq.

#### Scenario: Produce a combined report from many documents

- **GIVEN** a per-document jq program and readable JSON files
- **WHEN** the operator runs the reporter
- **THEN** compact records appear in input order, or no records appear on failure
