## Why

The AV1 and H.264 pair launchers were created before the clamp sweep and never carried the floor; their singles do. At 4K the difference is real: the H.264 pair finishes 11% sooner and the AV1 pair 8% sooner with 4-6% less CPU and identical outputs. At 1080 the AV1 pair is neutral and the H.264 pair gains slightly.

## What Changes

- Wrap the per-bank encode of `mac-pro-av1-pair` and `mac-pro-x264-pair` in `uclampset -m 1024`.
- Bank assignment, presets, depths and validation are untouched.

## Impact

- Affected specs: paired AV1 renders and paired H.264 renders.
- Batch pairs gain the floor at every size; 4K most of all.
