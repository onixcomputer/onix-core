## Context

Measured on generation 150 with the clamped launcher, four rotations, 32 × 32 MiB files:

| jobs | wall | CPU | manifest |
|---|---|---|---|
| 4 (current default) | 0.138 s | 0.511 s | 2432 bytes |
| 6 | 0.104 | 0.510 | 2432 |
| 8 | 0.072 | 0.509 | 2432 |

## Decision

Make eight jobs the default: 0.52× the four-job wall at 0.996× CPU.

## Gates

- Default manifest byte-identical to the four-job launcher.
- Default wall ≤0.60× the four-job arm and CPU ≤1.05×; `--jobs 4` stays within 1.05× of the old default.
- Invalid counts and operands keep exiting 64/66.

## Risks

Eight hashers run at once; measured CPU is flat because the work is unchanged.
