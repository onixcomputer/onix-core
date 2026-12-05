## Why

`mac-pro-sha256sum` hardcodes four workers. The Mac Pro leaves 20 CPUs idle at that setting and halving the wall time needs only more concurrent checksums: eight workers finish equal and uneven 1 GiB fixtures in 42% of the four-worker time while using less aggregate CPU.

## What Changes

- Add `--jobs 1..8` to the batch, defaulting to the qualified four so existing commands and manifests are unchanged.
- Feed the worker count to the existing ordered xargs pool; nothing else moves.

## Impact

- Affected spec: Mac Pro SHA-256 batch.
- Opt-in throughput; the default keeps the original bound.
