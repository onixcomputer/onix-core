## Context

Measured on generation 138 with two 24MP JPEGs, two rotations, each pack pinned to one bank with eight cjxl workers at effort 4:

| arm | wall | CPU | peak RSS | archives |
|---|---|---|---|---|
| serial, bank 0 twice | 0.565 s | 1.24 s | 606 MiB | 3572104 / 3704935 |
| paired, banks 0 and 1 | 0.287 | 1.28 | 606 | 3572104 / 3704935 |

The combined archive digest is identical (3adbac6f35e21890…); the paired wall is 0.51× serial.

## Decision

Ship the paired packer: bank 0 for the first JPEG, bank 1 for the second, one eight-worker cjxl instance per bank.

## Gates

- Each archive byte-identical to its serial pack.
- Paired wall ≤0.60× serial; CPU ≤1.25×.
- Wrong operand counts, flags and duplicate outputs exit 64; unreadable, non-JPEG or existing outputs exit 66; a failing job cancels its sibling.

## Risks

Two cjxl instances hold roughly two encoder working sets; measured peak stayed near 0.6 GiB.
