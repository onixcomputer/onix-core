## ADDED Requirements

### Requirement: Interleaved reviews can retain a two-entry causal working set

r[onix.britton-mac-pro.review-working-set] The Mac Pro reviewer MUST retain at most two caller-local prompt histories totaling at most 3 GiB between requests. It MUST select the longest identical causal prefix of at least 512 tokens, exclude the final prompt token and generated tokens, and evict the least recently used history before exceeding either limit. It MUST preserve 512-token prefill and the uncached command path without persistent or cross-caller reuse.

#### Scenario: Return to two interleaved documents

- **GIVEN** two different long references whose prompt histories fit within the combined limit
- **WHEN** one caller reviews them in alternating order during a single invocation
- **THEN** both returns reuse their exact prefix and match uncached greedy IDs on the qualification inputs
- **AND** both return latency medians are at least 25% lower than stock without material regressions on fresh or consecutive review requests

#### Scenario: Bound retained GPU memory

- **GIVEN** a third eligible prefix or a retention that would exceed the byte limit
- **WHEN** the reviewer stores its new history
- **THEN** it evicts the least recently used history before storing the new one
- **AND** a fresh invocation or an uncached invocation never reuses those entries
