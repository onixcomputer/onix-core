## Context

Measured on generation 143 with the launchers' own shapes, three rotations per arm, `uclampset -m 1024 --` wrapping each command:

| arm | plain | floor 1024 |
|---|---|---|
| x264 1080p8 | 0.261 s / 1.39 s CPU | 0.240 / 1.36 |
| AVIF 4K10 single | 0.833 / 2.42 | 0.794 / 2.24 |
| AVIF 4K10 pair | 0.860 / 4.81 | 0.800 / 4.50 |

Output sizes matched exactly (1154795, 18860189, 18860189/18941898).

## Decision

Clamp all three, with the same 1024 floor as x265 and AV1-single. The AVIF pair does gain here, unlike the AV1 pair, because aom's worker waits respond to the floor.

## Gates

- Byte sizes and source PSNR identical (x264) or bytes identical (AVIF), including the previously qualified AVIF pair digests.
- x264 wall ≤0.96×, CPU ≤1.0×; AVIF single wall ≤0.97× and CPU ≤0.96×; AVIF pair wall ≤0.96× and CPU ≤0.96×.
- Bank selection, depth flags and validation keep their behavior.

## Risks

The floor holds performance cores at high frequency during the encode; measured CPU does not rise on any arm.
