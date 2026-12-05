## Context

Measured on the running Mac Pro (generation 130) restoring a 256 MiB xz image of 268 one-MiB text files, two rotations per arm, bank 4–11, `-mem 64M`:

| processors | wall | CPU | peak RSS |
|---|---|---|---|
| 2 | 4.726 s | 9.58 s | 38 MiB |
| 4 | 2.368 | 9.52 | 39 |
| 6 | 1.580 | 9.50 | 40 |
| 8 | 1.192 | 9.47 | 39 |

Every arm reproduced the extracted tree manifest exactly, and CPU time is flat across counts because the decode work does not change.

## Decision

Default to eight processors and keep `--jobs 1..8` as the escape hatch. Eight is 0.50× the four-processor wall with 1.00× CPU and 1.00× RSS; the bounded-memory property comes from `-mem 64M`, not the thread count.

## Gates

- Extracted tree manifest identical to the source for the default and four jobs.
- Default ≤0.60× the installed wall, CPU ≤1.10×, RSS ≤1.25×; `--jobs 4` stays within 1.10× of the installed arm.
- Invalid counts and operands exit 64; existing destinations and unreadable images exit 66.

## Risks

More decode threads on a slow filesystem still read sequentially through one reader; only decompression fans out.
