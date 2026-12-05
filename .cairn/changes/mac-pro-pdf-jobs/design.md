## Context

Measured on the running Mac Pro (generation 127) rendering 600-DPI page PNGs through the installed mutool/pnmtopng pipeline, two rotations per arm:

| pages | 2 jobs | 6 jobs | 8 jobs |
|---|---|---|---|
| 24 | 6.821 s / 13.94 s CPU | 2.277 / 13.71 | 1.736 / 13.81 |
| 10 | 2.833 s / 5.78 s CPU | 1.148 / 5.74 | 1.143 / 5.76 |

Every arm produced the identical page-PNG set (one aggregate sha256 across pages) and identical total bytes (20750592 for 24 pages). Peak RSS stayed at 113 MiB because both tools stream; CPU time is flat.

## Decision

Expose the count as `--jobs 1..8` (default 2). Eight jobs is the measured ceiling: 0.25× the paired wall time on 24 pages and 0.40× on 10.

## Gates

- Page PNGs and total bytes identical to the installed launcher for the same input at the default and at eight jobs.
- Default within 1.10× of the installed wall; eight jobs ≤0.35× wall, CPU ≤1.10×, RSS ≤1.5×.
- Invalid job counts, unknown flags and missing operands exit 64; unreadable input keeps exiting 66.

## Risks

Higher counts raise transient process count, not memory; pages remain the unit of work.
