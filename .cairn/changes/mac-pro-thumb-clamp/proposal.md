## Why

The preview thumbnail path runs an unpinned ffmpeg job. With the same 1024 uclamp floor that helped the other short presets, a 24MP JPEG thumbnail finishes in 66% of its previous latency with 34% less CPU and identical bytes.

## What Changes

- Run `mac-pro-jpeg-thumbnail`'s ffmpeg exec under `uclampset -m 1024`.
- Lowres, scale, quality and validation are untouched.

## Impact

- Affected spec: JPEG thumbnail preset.
- Every preview thumbnail is about a third faster.
