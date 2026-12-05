## Context

Measured on generation 135 with two 1080p60 96-frame fixtures, two rotations, each encode pinned to one bank:

| arm | wall | CPU | per-file bytes |
|---|---|---|---|
| serial, bank 0 twice | 2.188 s | 15.99 s | 1543948 / 1511972 |
| paired, banks 0 and 1 | 1.086 | 15.22 | 1543948 / 1511972 |

Sizes match per file (matroska segment UIDs differ by mux) and the paired wall is 0.50× the serial arm with 0.95× CPU.

## Decision

Ship a paired renderer using bank 0 for the first file and bank 1 for the second, with the same preset, CRF and height switch as the single launcher. Peak memory doubles relative to one encode because two encoders run, which the co-resident 192 GiB machine carries comfortably.

## Gates

- Each output's size and source PSNR equals its serial single-file render (within 0.5% and 0.3 dB).
- Paired wall ≤0.60× the serial wall; CPU ≤1.25×; identical bytes across the two banks for identical settings.
- Wrong operand counts and unknown flags exit 64; unreadable inputs, existing outputs and unreadable heights exit 66; a failing job cancels its sibling.

## Risks

Two renders share the machine; callers that need the second bank free simply keep using `mac-pro-x265`.
