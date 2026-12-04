## Why

Two independent CPU-only completion jobs can occupy disjoint groups of eight Avalanche cores rather than contend for the same cores. The qualified path cuts pair latency without changing the per-job inference settings.

## What changes

Expose the locked AArch64 completion CLI and an offline eight-thread preset on the Mac Pro. Provide a two-job placement recipe; no daemon, downloaded model, device policy, provider routing or default configuration changes.
