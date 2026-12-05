## Context

Measured on generation 139 with two 1080p60 96-frame fixtures, three rotations, each encode pinned to one bank:

| arm | wall | CPU | peak RSS | per-file sizes |
|---|---|---|---|---|
| serial, bank 0 twice | 0.545 s | 2.76 s | 474 MiB | 1154795 / 1128873 |
| paired, banks 0 and 1 | 0.256 | 2.75 | 475 | 1154795 / 1128873 |

Sizes match per file and source PSNR is identical (38.009 / 37.855 dB); the paired wall is 0.47× serial.

## Decision

Ship a paired H.264 renderer using bank 0 for the first file and bank 1 for the second, with x264's automatic thread count inside each bank as measured best for this preset.

## Gates

- Each output's size and source PSNR equals its serial render (within 0.5% and 0.3 dB).
- Paired wall ≤0.60× serial; CPU ≤1.25×.
- Wrong operand counts, unknown flags and duplicate outputs exit 64; unreadable inputs and existing outputs exit 66; a failing job cancels its sibling.

## Risks

Two x264 instances share the machine briefly; memory held near 0.5 GiB in the measurement.
