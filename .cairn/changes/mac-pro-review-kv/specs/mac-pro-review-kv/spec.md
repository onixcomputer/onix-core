## ADDED Requirements

### Requirement: Repeated reviews reuse only an identical causal prefix

r[onix.britton-mac-pro.review-kv] The Mac Pro reviewer MUST keep 512-token GPU prefill blocks while admitting the longest identical caller-local prefix of at least 512 tokens, even when it ends inside a prefill block. It MUST exclude the final prompt token and generated tokens, trim every layer to the verified offset, retain at most 3 GiB of KV state, and preserve the uncached command path.

#### Scenario: Admit and deploy exact-prefix reuse

- **GIVEN** two different questions about the same reference and a physical M2 Ultra GPU
- **WHEN** the tuned reviewer processes them in the same invocation
- **THEN** the second request reuses the exact shared prefix and produces the same greedy IDs as uncached replay on the qualification fixtures
- **AND** fresh requests keep the 512-token prefill schedule and do not materially regress
- **AND** the Clan switch preserves restricted and root SSH, storage tuning and previous boot recovery

#### Scenario: Bypass or reject prefix reuse

- **GIVEN** `--no-cache` or no identical prefix of at least 512 tokens
- **WHEN** the reviewer starts a request
- **THEN** it generates with fresh KV state and never reuses a different prompt's state
