# Design

## Decision

Pass `-p 16` (one process per performance core) in `mac-pro-zip-artifact`.

## Measured

512 MiB text fixture, level 6, three rotations:

| processes | wall (median) | CPU | size |
|---|---|---|---|
| 2 (installed) | 684 ms | 1.50-1.73 s | 55,146,033-42 |
| 8 | 211 ms (0.31x) | 1.59-1.66 s | +0.0002% |
| 16 | 130 ms (0.19x) | 1.84-2.55 s | +0.0003% |
| 24 | 168 ms | 2.32-2.66 s | +0.0002% |

pigz resets the Deflate dictionary per block, so more processes nudge size by a
few hundred bytes; the member digest is identical. 24 workers oversubscribe the
16 performance cores.

## Risks

- CPU roughly 1.3-1.5x; the output grows a negligible amount.
- ZIP remains standard and independently readable.
