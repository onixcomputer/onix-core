# Design

## Decision

Set `djxl --num_threads 16` in the restore branch; pack keeps eight banked
threads.

## Measured

96 MP JPEG, five rotations:

| threads | wall (median) | CPU | output |
|---|---|---|---|
| 8 (installed) | 505 ms | 0.90 s | original JPEG |
| 16 | 477 ms (0.944x) | 0.94 s | byte-identical |

## Risks

- Decode uses both performance clusters; restores no longer stay on one bank.
- Output bytes are unchanged.
