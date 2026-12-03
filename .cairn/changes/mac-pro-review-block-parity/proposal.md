## Problem

On the deployed Mac Pro reviewer, switching between questions on the same document reused 824 prompt tokens and changed the greedy reply at token 49. The earlier short-output tests did not reach the divergence.

## Change

Reuse only complete 512-token prefill blocks. Recompute the residual prompt so prefill resumes at the same boundary as an uncached run. Keep the model, two-entry cache, 3 GiB retention limit, and restricted SSH command set unchanged.

## Success criteria

The exact package must match uncached greedy IDs and text for the default completion budget on the physical M2 Ultra, including the divergent question and two interleaved references. Kernel, initrd, renderer, SSH policy, and boot recovery are not part of this change.
