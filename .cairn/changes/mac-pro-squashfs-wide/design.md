# Design

## Decision

Default `jobs=16`, accept `[1-9]|1[0-6]`, and taskset to both performance banks
(`lib.concatStringsSep "," performanceBanks` = `4-11,16-23`). The cache,
strict errors and checks are untouched.

## Measured

381 MiB binary tree (Mesa and FFmpeg), xz image, three rotations:

| arm | wall (median) | CPU |
|---|---|---|
| 8 processors on 4-11 (installed) | 438 ms | 2.97 s |
| 16 processors on 4-11,16-23 | 302 ms | 3.01-3.36 s |
| 24 processors unpinned | 308-406 ms | 3.57-4.13 s |

Unpinned all-CPU use raised CPU without wall benefit; the two P clusters are the
sweet spot.

## Risks

- Sixteen unsquashfs workers each hold a decompression window; peak RSS rises
  with the worker count but the 64 MiB cache bound is unchanged.
- The tree is identical; only scheduling changes.
