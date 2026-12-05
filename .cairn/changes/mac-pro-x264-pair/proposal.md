## Why

`mac-pro-x264` renders on one bank. Two H.264 review copies therefore run back to back while the other bank idles. Measured on generation 139, two concurrent renders on banks 0 and 1 take 47% of the serial wall time at equal CPU and identical per-file output.

## What Changes

- Add `mac-pro-x264-pair`, rendering two inputs at once with the same `veryfast` CRF 23 shape as the single launcher, one per bank.
- Refuse colliding or existing outputs, unreadable inputs and wrong operand counts; cancel the sibling when one job fails.

## Impact

- Affected spec: paired H.264 renders.
- Batch H.264 renders gain the second bank; the single launcher is unchanged.
