## Context

Measured on the running Mac Pro (generation 129) restoring 768 MiB of incompressible data, three rotations per arm, output to `/dev/null` and every arm's digest checked against the source:

| jobs | wall | CPU | peak RSS |
|---|---|---|---|
| 2 | 0.205 s | 0.36 s | 53 MiB |
| 4 | 0.127 | 0.40 | 86 |
| 6 | 0.102 | 0.42 | 130 |
| 8 | 0.088 | 0.46 | 149 |

All arms and rotations reproduced the source digest.

## Decision

Expose the count as `--jobs 1..8` (default 4). Eight is 0.70× the four-worker wall at 1.17× CPU and 1.73× peak RSS; the default keeps the previous bound.

## Gates

- Digest identical to the source for the default and eight jobs.
- Default within 1.10× of the installed wall; eight jobs ≤0.85× wall, CPU ≤1.25×, RSS ≤1.8×.
- Invalid counts and operands exit 64; missing files keep exiting 66.

## Risks

Eight decoders hold roughly 150 MiB versus 90; callers that pinned the old memory profile keep the default.
