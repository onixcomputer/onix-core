## Why

`mac-pro-jpeg-xl pack` transcodes on one bank. Archiving two photos therefore takes two serial passes while the other bank idles. Measured on generation 138, two lossless JPEG-to-JXL packs on banks 0 and 1 take 51% of the serial wall time with equal CPU and byte-identical archives.

## What Changes

- Add `mac-pro-jpeg-xl-pair IN0.jpg OUT0.jxl IN1.jpg OUT1.jxl`, packing two JPEGs at once with the same effort, worker count and lossless-JPEG flags as the single pack path.
- Refuse colliding or existing outputs, unreadable or non-JPEG inputs and wrong operand counts; cancel the sibling when one job fails.

## Impact

- Affected spec: banked JPEG XL.
- Batch archiving gains the second bank; the single pack/restore launcher is unchanged.
