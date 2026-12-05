## Why

`mac-pro-av1` renders on one performance bank. Two independent AV1 review copies therefore run back to back while the other eight-CPU bank idles. Measured on generation 136, two concurrent renders on banks 0 and 1 take half the serial wall time at equal CPU and identical per-file bytes, at both depths.

## What Changes

- Add `mac-pro-av1-pair`, rendering two inputs at once with the same preset, CRF, four-worker pinning and optional `--main10` as the single launcher.
- Refuse colliding or existing outputs, unreadable inputs and wrong operand counts; cancel the sibling when one job fails.

## Impact

- Affected spec: paired AV1 renders.
- Batch AV1 encodes gain the second bank; the single launcher is unchanged.
