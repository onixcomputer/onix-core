## Context

Measured on the running Mac Pro (generation 124) with a 3840×2160 16-bit PNG source, three rotations per arm, lossless YUV444 aom at speed 8 with 2×2 tiles and row-mt:

| arm | wall | CPU | RSS | bytes | PSNR |
|---|---|---|---|---|---|
| stock, unpinned, `-d 10 -j 8` | 0.684 s | 2.06 s | 448 MiB | 15229797 | 83.710 dB |
| banked, `-j 8 -d 10` | 0.673 | 1.89 | 451 | 15229797 | 83.710 |
| banked, `-j 4 -d 10` | 0.741 | 1.81 | 447 | 15229797 | 83.710 |

Every arm produced identical AVIF bytes, and `avifdec --info` reported 10-bit YUV444. The pinned eight-worker shape stays at parity with stock (0.98× wall, 0.92× CPU), so no new threading shape is introduced.

## Decision

Expose the depth as `--depth 8|10` (default 8) and keep the existing eight pinned jobs. Four workers lost 10% wall and produced no size or quality benefit.

## Gates

- 8-bit: byte-identical output to the installed launcher, wall and CPU within 1.10×.
- 10-bit: `avifdec` reports depth 10, both banks produce identical bytes, wall ≤1.05× stock and CPU ≤1.05× stock, RSS ≤1.25×, decoded PSNR ≥80 dB.
- Unknown depths, flags and operand counts exit 64; the existing-destination guard stays.

## Risks

Ten-bit lossless files are larger than 8-bit ones; that is inherent to the requested depth and not a regression of the default path.
