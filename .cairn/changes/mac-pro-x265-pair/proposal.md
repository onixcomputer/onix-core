## Why

Every banked launcher uses one 8-CPU performance bank, so two independent review renders run one after another while the second bank idles. Measured on generation 135, rendering two 1080p files concurrently on banks 0 and 1 takes half the serial wall time with the same total CPU and equal per-file output.

## What Changes

- Add `mac-pro-x265-pair`, which renders two inputs at once, one per performance bank, with the same height-aware thread shape as `mac-pro-x265` and an optional `--main10` for both files.
- Refuse colliding or existing outputs, unreadable inputs, missing heights and wrong operand counts; kill the sibling if one encode fails.

## Impact

- Affected spec: paired HEVC renders.
- Batch review renders gain the second bank; the single-file launcher and the root-only paired slices are untouched.
