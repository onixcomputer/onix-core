# Design

## Decision

Parse a leading `--bank 0|1|wide`; map to the bank taskset and thread count
(banked 3 as today, wide 16 on both P clusters). Everything else is unchanged.

## Measured

3 GiB sweep, 5 rotations, same 24 matches in every arm:

| arm | wall (median) | CPU |
|---|---|---|
| 3 threads on 4-11 (installed) | 153 ms | 0.39-0.57 s |
| 6 threads on 4-11 | 105 ms | 0.60 s |
| 8 threads on 4-11 | 104 ms | 0.78 s |
| 16 threads on both clusters | 55 ms | 0.77 s |

## Risks

- The wide arm uses more CPU than three threads but less than eight banked, and
  saturates both clusters; the default stays bank 0 for coexistence.
- Output order follows ripgrep's finish order; the matched set is unchanged.
