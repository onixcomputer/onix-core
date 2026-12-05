## Why

The clamp sweep found three more presets where the default utilization floor costs real time: the JSON lane pool and the SHA-256 batch finish in 66% and 58% of their previous wall time with the 1024 floor, and the Zstandard stream saves 6-11% on pack and restore. All produce identical bytes.

## What Changes

- Run `mac-pro-zstd` pack/restore, `mac-pro-sha256sum` and `mac-pro-json-batch` under a 1024 uclamp floor.
- Worker counts, buffers, ordering and validation are untouched.

## Impact

- Affected specs: zstd streams, SHA-256 batch, three-lane JSON reporting.
- Batch hashing and JSON reporting nearly halve; Zstandard gains modestly.
