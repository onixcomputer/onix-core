## Context

Measured on the running Mac Pro (generation 123) with 10-bit 4:2:0 fixtures, preset 6 CRF 30, two rotations per arm, taskset bank 4–11:

| layout | stock | bank only | lp=8 pin | lp=4 pin |
|---|---|---|---|---|
| 1080p60 48 frames | 2.929 s / 17.2 s CPU | 1.131 / 5.0 | 1.118 / 5.0 | 1.057 / 4.9 |
| 4K30 12 frames | 3.121 / 14.6 | 1.679 / 5.7 | 1.750 / 5.9 | 1.425 / 5.4 |

Sizes were identical across every arm (1392357 1080p, 1352913 4K) and source PSNR was 42.124 dB / 41.931 dB throughout. lp=4 also cut peak RSS (1360 vs 1812 MiB, 3183 vs 4754 MiB).

## Decision

Add `--main10` with the same flag loop as the other banked launchers and pass `lp=4:pin=1` only on that path. One mapping serves both heights: lp=4 beat lp=8 and bank-only at 1080p and 4K, and matches their quality and size exactly.

## Gates

- 8-bit: same bytes and PSNR as the installed launcher, wall and CPU within 1.10×.
- 1080p10: wall ≤0.45× and CPU ≤0.40× of stock, worst ≤0.50×, size within 0.5%, PSNR within 0.3 dB.
- 4K10: wall ≤0.55×, CPU ≤0.45×, RSS ≤1.25×, size within 0.5%, PSNR within 0.3 dB.
- `--bank 1` reproduces the default bytes; unknown flags, banks and operand counts exit 64.

## Risks

`pin=1` requires the cpuset the launcher already sets; stock FFmpeg and the paired AV1 preview slices are untouched.
