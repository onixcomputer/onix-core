## Why

The SHA-256 batch defaults to four workers, chosen before the uclamp floor. With the clamp, eight workers finish the 1 GiB set in 52% of the four-worker wall at flat aggregate CPU and byte-identical manifests.

## What Changes

- Default `--jobs` to eight; the flag still accepts 1..8.
- Ordered publication, scratch handling and validation are untouched.

## Impact

- Affected spec: Mac Pro SHA-256 batch.
- Default batch hashing nearly halves.
