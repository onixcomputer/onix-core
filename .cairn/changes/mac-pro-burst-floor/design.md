## Context

Measured on generation 140 with three consecutive one-frame 1080p x265 `slow` renders, four rotations, arms reversed and repeated to rule out ordering:

| floor | wall | CPU | worst |
|---|---|---|---|
| none | 0.946 s | 2.92 s | 0.993 |
| 0 | 0.893 | 2.77 | 0.920 |
| 512 | 0.717 | 2.43 | 0.739 |
| 768 (current) | 0.504 | 1.74 | 0.507 |
| 1024 | 0.428 | 1.47 | 0.431 |

The repeated 1024 arm (0.432 s) matched the first. The original burst change measured 7.82 / 6.94 / 5.24 / 4.15 ms for floors 0 / 512 / 768 / 1024 on a callback probe and selected 768 as the smallest passing floor; the heavier burst shows the throughput and CPU cost of that choice.

## Decision

Use 1024. The wrapper remains opt-in for latency-sensitive commands; the CPU saving comes from finishing the work rather than idling in spin-waits.

## Gates

- Short-burst wall ≤0.92× and CPU ≤0.92× the 768 launcher (the probe saw 0.85× and the exact pair 0.88× / 0.87×).
- Exit statuses propagate (false → 1, `exit 42` → 42) and missing operands still exit 64.
- No affinity or privilege change; the wrapper still forbidden for long jobs by documentation.

## Risks

A 1024 floor raises minimum frequency for the job's duration; that is the point of an opt-in burst wrapper, and the measured CPU time still falls.
