## Context

Measured on generation 136, two rotations, each encode pinned to one bank with `lp=4:pin=1`:

| layout | serial, bank 0 twice | paired, banks 0 and 1 |
|---|---|---|
| 1080p8, 48 frames | 1.734 s / 8.45 s CPU | 0.873 / 8.38 |
| 4K10, 24 frames | 4.176 / 18.91 | 2.131 / 19.02 |

Per-file sizes match exactly (1391315/1374157 and 2760564/2758459); the paired wall is 0.50× and 0.51× serial. AV1 batches at 4K need roughly 7 GiB of encoder RSS for a pair, which the 192 GiB machine carries.

## Decision

Ship a paired AV1 renderer: bank 0 for the first file, bank 1 for the second, one four-worker SVT instance per bank, depth selected once for both.

## Gates

- Each output's size and source PSNR equals its serial render (within 0.5% and 0.3 dB).
- Paired wall ≤0.60× serial on both layouts; CPU ≤1.25×.
- Wrong operand counts and unknown flags exit 64; unreadable inputs, existing outputs and colliding outputs exit 66/64; a failing job cancels its sibling.

## Risks

Two AV1 encoders peak near 7 GiB of RSS at 4K; callers with tight memory keep using the single launcher.
