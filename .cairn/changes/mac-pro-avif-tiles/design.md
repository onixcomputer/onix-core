## Context

Measured on generation 154 with a 3840×2160 16-bit PNG, three rotations, eight pinned workers under the clamp:

| layout | wall | CPU | size |
|---|---|---|---|
| 2×2 (current) | 0.800 s | 2.247 s | 18860189 |
| 1×1 | 1.579 | 2.246 | 18861246 |
| 4×2 | 0.716 | 2.244 | 18862306 |
| 4×4 | 0.714 | 2.249 | 18868829 |

CPU is flat; decoded pixels are lossless in every layout.

## Decision

Use 4×2 tiles; 4×4 improves wall by another 0.2% only and grows the archive further.

## Gates

- Wall ≤0.95× the 2×2 arm; archive size ≤1.001× and decoded pixels identical.
- Pair wall ≤0.95× its 2×2 arm with decoded pixels identical.
- Depths, bank flags and validation unchanged.

## Risks

Tile-independent coding costs a fraction of a percent in size; the measured delta is 0.011%.
