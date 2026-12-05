## Context

Measured on generation 142 with the launcher's own shapes, three rotations per arm:

| arm | plain | floor 1024 |
|---|---|---|
| 1080p8 single | 0.851 s / 4.18 s CPU | 0.796 / 4.04 |
| 4K10 single | 2.062 / 9.40 | 1.870 / 8.83 |
| 1080p8 pair | 0.832 / 8.24 | 0.818 / 8.00 |

Sizes matched exactly (1391315 and 2735058 bytes). The pair gains under 2%, so it stays unchanged to avoid an unjustified clamp.

## Decision

Clamp the single launcher only, with the same floor generation 142 applied to x265.

## Gates

- Sizes and source PSNR identical to the unclamped launcher.
- 1080p wall ≤0.97×, 4K wall ≤0.95×, CPU ≤0.98×.
- Bank selection, depth flags and validation keep their behavior.

## Risks

The floor holds performance cores at high frequency during the render; the measured CPU time falls, so this is not wasted energy.
