## Why

Only the `--main10` path passes `lp=4:pin=1`; the 8-bit default lets SVT pick its own parallelism inside the eight-CPU bank. Measured on generation 133, pinning four workers cuts 17% of the 4K wall time, 4% at 1080p, and 43% of 4K peak RSS, with identical bytes and quality.

## What Changes

- Pass `-svtav1-params lp=4:pin=1` on both depths; the depth flag only chooses the pixel format now.
- Nothing else changes: bank pin, preset, CRF, validation and output naming stay.

## Impact

- Affected spec: banked SVT-AV1 render.
- The default 8-bit path gains the measured savings; the 10-bit path keeps its qualified shape.
