## Reuse rule

Compare token IDs through the longest common causal prefix, excluding the final prompt token. Round its length down to a multiple of 512 before selecting a saved history. Resuming after a complete block keeps the uncached block boundaries; the matching partial block is recomputed. This trades some cache-hit latency for avoiding the observed change in greedy output. LRU selection, trimming, and retention limits are unchanged.

## Qualification and operation

Build the pinned Onix package and run it offline on the physical renderer with the default 128-token budget. Compare tokens and text to `--no-cache` on the short reproducer and on longer interleaved references. Check the reuse offsets, misses, two-entry memory cap, and physical dispatch. Until the qualified package is active, callers that need exact replay should use `mlx-review --no-cache --metrics` over the existing restricted SSH login. Neither the CLI allowlist nor the uncached path changes.
