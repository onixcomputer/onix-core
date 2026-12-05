## Context

Measured on generation 137 with two 3840×2160 16-bit PNG fixtures, two rotations, each encode pinned to one bank with `-j 8`:

| arm | wall | CPU | peak RSS | outputs |
|---|---|---|---|---|
| serial, bank 0 twice | 1.755 s | 4.85 s | 477 MiB | 18860189 / 18941898 |
| paired, banks 0 and 1 | 0.913 | 4.99 | 478 | 18860189 / 18941898 |

The combined output digest is identical (b1e6b96a984456e8…), and the paired wall is 0.52× serial with 1.03× CPU.

## Decision

Ship the paired AVIF encoder: bank 0 for the first PNG, bank 1 for the second, depth selected once for both, eight workers per job.

## Gates

- Each output byte-identical to its serial render.
- Paired wall ≤0.60× serial; CPU ≤1.25×; both depths verified.
- Wrong operand counts and unknown flags exit 64; unreadable inputs, existing outputs and colliding outputs exit 66/64; a failing job cancels its sibling.

## Risks

Two aom instances briefly hold twice the encoder RSS; measured peak stayed under 0.5 GiB.
