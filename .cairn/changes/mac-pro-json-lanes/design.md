## Context

Measured on the running Mac Pro (generation 125) with a jq projection over 72 documents of 5,000 items and 40 documents of 20,000 items, three rotations per arm, lanes pinned to CPUs 4–11:

| layout | installed, 3 lanes | new default | 6 lanes | 8 lanes |
|---|---|---|---|---|
| 72 × 5,000 items | 105.9 ms | 111.7 | 63.7 | 52.6 |
| 40 × 20,000 items | 252.7 | 253.7 | 150.6 | 122.4 |

CPU at eight lanes was 1.11× and 1.16× the installed arm; peak RSS stayed at 5.33 and 15.08 MiB. Every arm produced byte-identical ordered output. A lighter 500-item fixture plateaus at six lanes because launcher scratch overhead dominates, so heavier reports are the target.

## Decision

Expose the lane count as `--lanes 1..8` (default 3, the qualified CPU-bounded shape). Eight lanes is the throughput point on real report sizes: it halves the heavy set and cuts 40% from the small one, within the CPU and RSS gates. The default path is unchanged.

## Gates

- Output remains byte-identical to the installed three-lane launcher for the same inputs at 3 and 8 lanes.
- Eight lanes: wall ≤0.60× the installed arm on both layouts, CPU ≤1.25×, RSS ≤1.25×.
- Invalid lane counts, unknown flags and missing operands exit 64; unreadable inputs exit 66; the default stays within 1.10× of the installed arm.

## Risks

Extra lanes raise CPU time up to 1.16× on heavy sets; the flag is opt-in and the default keeps the original bound.
