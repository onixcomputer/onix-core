## Why

`mac-pro-avif` encodes on one performance bank. Two independent 4K stills therefore run back to back while the other bank idles. Measured on generation 137, two lossless 10-bit encodes on banks 0 and 1 take 52% of the serial wall time with equal CPU and byte-identical outputs.

## What Changes

- Add `mac-pro-avif-pair`, encoding two PNGs at once with the same eight-worker lossless aom shape as the single launcher and a shared `--depth 8|10`.
- Refuse colliding or existing outputs, unreadable inputs and wrong operand counts; cancel the sibling when one job fails.

## Impact

- Affected spec: paired lossless AVIF.
- Batch still encodes gain the second bank; the single launcher is unchanged.
