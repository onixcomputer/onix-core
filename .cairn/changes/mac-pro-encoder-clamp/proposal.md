## Why

Generations 141-143 showed that the scheduler's low utilization floor leaves performance on the table for banked encoders. The remaining H.264 and lossless AVIF launchers show the same effect at smaller magnitude: 8% wall on x264, 5% on a 4K AVIF still and 7% on the AVIF pair, with equal or lower CPU and identical outputs.

## What Changes

- Wrap `mac-pro-x264`, `mac-pro-avif` and `mac-pro-avif-pair` execs in `uclampset -m 1024` inside their bank pins.
- Presets, CRF, lossless flags, depth selection and validation are untouched.

## Impact

- Affected specs: banked H.264 render, banked lossless AVIF, paired lossless AVIF.
- The three encoders finish sooner at the same bytes; CPU falls on AVIF, holds on x264.
