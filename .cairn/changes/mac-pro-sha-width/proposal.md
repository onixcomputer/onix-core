# A wider SHA-256 batch

## Why

The batch defaults to eight workers. On a 6 GiB sweep of 64 files, 32 workers
finish in 0.18 s against 0.52 s at eight (0.34x) while summed CPU is slightly
lower and the manifest bytes are unchanged; 48 and 64 workers were no faster.
The machine has 16 performance and 8 efficiency cores; the pool was capped at
eight with no bank pin.

## What Changes

- `mac-pro-sha256sum` defaults to 32 workers and accepts `--jobs 1..32`.
- Ordering, scratch publication and fail-closed behavior are unchanged.

## Impact

- Affected specs: `mac-pro-sha-width` (MODIFIED `onix.britton-mac-pro.sha256-batch`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
