## Why

With intra-only FFV1, large lossless editing intermediates can spend more time encoding and decoding than the workflow needs. Native MagicYUV with four workers on one performance bank offers an exact-pixel, seekable alternative for scratch files at a moderate size premium.

## Scope

Expose only an opt-in Mac Pro preset. Keep FFV1 for archives; MagicYUV has different decoder compatibility and does not provide FFV1's per-slice CRC protection. No package, kernel, graphics, default codec or management changes.
