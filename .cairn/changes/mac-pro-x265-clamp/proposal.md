## Why

The banked x265 launchers pin eight CPUs but leave the scheduler's utilization floor at its default, so the performance complex runs below its top frequency. On the same fixtures a 1024 uclamp floor cuts 15% of the 1080p wall and 37% of the 1440p wall, with 16-25% less aggregate CPU, because x265's worker spin-waits resolve sooner. Sizes are unchanged.

## What Changes

- Run `mac-pro-x265` and `mac-pro-x265-pair` under `uclampset -m 1024` inside their bank pin.
- Preset, CRF, height switch, depth flags and validation are untouched.

## Impact

- Affected spec: banked HEVC Main render and paired HEVC renders.
- Every x265 render finishes sooner with less CPU at the same output.
