## Why

The banked AV1 launcher pins eight CPUs but leaves the scheduler's utilization floor low, so SVT runs below top frequency and its worker waits cost time. Measured on generation 142 with the 1024 floor the single renderer finishes 6% sooner at 1080p and 9% sooner at 4K, with 4-6% less CPU and identical bytes. The paired renderer shows no meaningful gain, so only the single launcher changes.

## What Changes

- Run `mac-pro-av1` under `uclampset -m 1024` inside its bank pin.
- Preset, CRF, four-worker pinning, depth flags and validation are untouched; the pair keeps its measured shape.

## Impact

- Affected spec: banked SVT-AV1 render.
- Single AV1 renders finish sooner with less CPU at the same output.
