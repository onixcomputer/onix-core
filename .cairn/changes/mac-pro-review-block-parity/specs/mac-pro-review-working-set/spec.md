## MODIFIED Requirements

### Requirement: Interleaved reviews can retain a two-entry causal working set

r[onix.britton-mac-pro.review-working-set] The Mac Pro reviewer MUST retain at most two caller-local prompt histories totaling at most 3 GiB between requests. It MUST select the longest identical causal prefix consisting of complete 512-token blocks, excluding the final prompt token and generated tokens. It MUST evict the least recently used history before exceeding either limit and preserve the uncached command path without persistent or cross-caller reuse.

#### Scenario: Return to two interleaved documents

- **GIVEN** two different long references whose prompt histories fit within the combined limit
- **WHEN** one caller reviews them in alternating order during a single invocation
- **THEN** both returns reuse their complete matching blocks and match uncached greedy IDs and text on the qualification fixtures

#### Scenario: Bound retained GPU memory

- **GIVEN** a third eligible prefix or a retention that would exceed the byte limit
- **WHEN** the reviewer stores its new history
- **THEN** it evicts the least recently used history before storing the new one
- **AND** a fresh invocation or an uncached invocation never reuses those entries
