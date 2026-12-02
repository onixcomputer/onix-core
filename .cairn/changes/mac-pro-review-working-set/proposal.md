## Why

A newer reference displaces the Mac Pro reviewer's entire prompt history. Switching back forces the physical GPU to prefill the old document again even when its identical causal prefix would fit in the existing unified-memory budget.

## What changes

Keep up to two caller-local prompt histories inside the existing combined 3 GiB retained KV limit. Reuse only the longest identical causal prefix and evict the least recently used entry on count or byte pressure.

## Impact

Only requests sent through the same reviewer invocation can reuse either entry. No persistent cache, runtime change, changed prefill width, or expanded SSH access. Deploy only after exact-token, memory, latency, and boot-recovery gates pass.
