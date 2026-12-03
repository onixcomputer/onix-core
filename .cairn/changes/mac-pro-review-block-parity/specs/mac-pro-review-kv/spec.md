## MODIFIED Requirements

### Requirement: Repeated reviews reuse only an identical causal prefix

r[onix.britton-mac-pro.review-kv] The Mac Pro reviewer MUST keep 512-token GPU prefill blocks and admit only the longest identical caller-local prefix that consists of complete blocks. It MUST exclude the final prompt token and generated tokens, trim every layer to the verified offset, retain at most 3 GiB of KV state, and preserve the uncached command path.

#### Scenario: Switch between questions on the same reference

- **GIVEN** two different questions about the same reference, including a match that ends within a prefill block
- **WHEN** the reviewer processes them in the same invocation on a physical M2 Ultra GPU
- **THEN** it recomputes the partial block and matches uncached greedy IDs and text on the qualification fixtures at the default completion budget
- **AND** fresh requests retain the same 512-token prefill layout
- **AND** the Clan switch preserves restricted and root SSH, storage tuning and previous boot recovery

#### Scenario: Bypass or reject prefix reuse

- **GIVEN** `--no-cache` or no complete matching prefix block
- **WHEN** the reviewer starts a request
- **THEN** it generates with fresh KV state and never reuses a different prompt's state
