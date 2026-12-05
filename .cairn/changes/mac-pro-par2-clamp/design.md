## Context

Measured on generation 144 with 128 MiB in 8 files, three rotations per arm:

| shape | plain | floor 1024 |
|---|---|---|
| create r5 with `-t4` | 0.269 s / 0.97 s CPU | 0.248 / 0.80 |
| create r30 automatic threads | 0.659 / 3.52 | 0.654 / 3.50 |

Sizes and digests matched every run. SquashFS restores were measured the same way and were identical with and without the floor (0.599 s), so that preset is left alone.

## Decision

Clamp the par2 preset; the default create path wins 8% wall and 17% CPU while heavy parity is neutral.

## Gates

- r5 create: byte-identical recovery files, wall ≤0.97×, CPU ≤0.90× (measured 0.96× and 0.87×).
- r30 create: byte-identical within 1.02× wall.
- Verify still reports success; invalid usage and banks keep their exit codes.

## Risks

The floor holds performance cores high for the job's duration; measured CPU does not rise on either shape.
