## Why

The banked AV1 launcher pins a performance bank but always writes 8-bit 4:2:0, so 10-bit HDR or film-grain review copies fall back to stock FFmpeg, which is unpinned and lets SVT pick a parallelism that oversubscribes the 24-core Mac Pro (`Level of Parallelism: 6` on 1080p).

## What Changes

- Add `--main10` to `mac-pro-av1`; the 8-bit default and the `--bank` contract stay unchanged.
- On the 10-bit path pass `-svtav1-params lp=4:pin=1` so SVT pins four workers inside the selected bank.

## Impact

- Affected spec: banked SVT-AV1 render.
- Rendered quality, output size and resource use are bounded by the gates below.
