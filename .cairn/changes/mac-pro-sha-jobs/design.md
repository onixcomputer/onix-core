## Context

Measured on the running Mac Pro (generation 128), three rotations per arm, RAM-resident fixtures:

| layout | 4 jobs | 6 jobs | 8 jobs |
|---|---|---|---|
| 1,024 × 1 MiB equal files | 1.038 s / 3.75 s CPU | 0.669 / 3.53 | 0.440 / 2.92 |
| 512 uneven files, 1 GiB | 0.657 s / 2.42 s CPU | 0.432 / 2.32 | 0.279 / 1.93 |

Every arm produced the identical manifest (one aggregate sha256), and peak RSS stayed near 4 MiB. Aggregate CPU fell at eight because shorter waves spend less time contending for the same pages.

## Decision

Expose the count as `--jobs 1..8` (default 4). Eight is the measured ceiling: 0.42× and 0.42× the four-worker wall time.

## Gates

- Manifests byte-identical to the installed launcher for the same inputs at the default and at eight jobs.
- Default within 1.10× of the installed wall; eight jobs ≤0.60× wall, CPU ≤1.10×, RSS ≤1.5×.
- Invalid counts and operands exit 64; missing or unreadable files exit 66; ordering, duplicates and special names stay.
