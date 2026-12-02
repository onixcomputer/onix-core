## ADDED Requirements

### Requirement: Reviewer startup uses independent CPU work without weakening integrity

r[onix.britton-mac-pro.review-startup] The Mac Pro reviewer MUST check for its pinned physical GPU runtime before starting asset verification, verify all vendor files before importing from them, and complete checkpoint file-set and SHA-256 verification before model load. Startup MAY overlap immutable checkpoint verification and verified vendor import, with at most one temporary worker. SSH restrictions and caller-local KV reuse MUST remain unchanged.

#### Scenario: Admit a faster fresh review

- **GIVEN** warm pinned asset pages, a physical M2 Ultra GPU and two related qualification requests
- **WHEN** a fresh reviewer process serves the requests
- **THEN** median process-to-first-response time is at least 10% and 150 ms lower than stock
- **AND** greedy output IDs, cache behavior and physical dispatch are preserved, with no more than 5% regression in in-process first-token and response medians
- **AND** the Clan switch preserves pinned management, storage policy and the prior boot slot

#### Scenario: Reject unverified assets

- **GIVEN** a vendor or checkpoint file-set or digest mismatch
- **WHEN** the reviewer starts
- **THEN** it refuses vendor import for a vendor mismatch or model load for a checkpoint mismatch and emits no review response
