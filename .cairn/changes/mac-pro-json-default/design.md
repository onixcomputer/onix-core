## Context

Measured on generation 148 with the launcher's own clamped shape, five rotations, 72 documents of 5,000 items:

| lanes | wall | CPU | output bytes |
|---|---|---|---|
| 3 (current default) | 0.077 s | 0.218 s | 2438 |
| 6 | 0.044 | 0.223 | 2438 |
| 8 | 0.037 | 0.226 | 2438 |

## Decision

Make eight lanes the default: 0.49× the three-lane wall at 1.04× CPU with identical bytes.

## Gates

- Default output byte-identical to the three-lane launcher.
- Default wall ≤0.60× the three-lane arm and CPU ≤1.05×; `--lanes 3` stays within 1.05× of the old default.
- Invalid counts and operands keep exiting 64.

## Risks

Eight jq lanes run at once; measured peak memory is unchanged at this document size.
