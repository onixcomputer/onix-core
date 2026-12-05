## Why

`mac-pro-gunzip-parallel` passes `-P 4`. On the Mac Pro, eight parallel decoders finish a 768 MiB incompressible archive in 70% of the four-worker wall time with the same verified output; the four-worker cap was chosen as the smallest budget that beat the single-threaded decoder, not as the fastest safe point.

## What Changes

- Add `--jobs 1..8` to the restore, defaulting to the qualified four so existing commands and memory bounds are unchanged.
- Pass the count to rapidgzip's `-P`; decompression, verification and archive bytes do not move.

## Impact

- Affected spec: parallel gzip restore.
- Opt-in throughput; peak RSS grows with the count, which the flag makes explicit.
