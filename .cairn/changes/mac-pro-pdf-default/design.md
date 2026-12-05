## Context

Measured on generation 128 with a 24-page 600-DPI fixture, two rotations per arm (same fixture and harness reused here):

| arm | wall | CPU | peak RSS |
|---|---|---|---|
| installed pair (2 pages) | 6.823 s | 13.76 s | 113 MiB |
| six pages | 2.299 | 13.53 | 113 |
| eight pages | 1.741 | 13.58 | 113 |

All arms produced the identical page-PNG set and total bytes.

## Decision

Make eight pages the default. Eight is 0.26× the pair wall with 0.99× CPU and 1.00× peak RSS; the earlier flag made this opt-in only because it was new, not because it costs memory.

## Gates

- Page PNGs and total bytes identical to the installed launcher for the same input.
- Default ≤0.35× the pair wall, CPU ≤1.10×, RSS ≤1.5×; `--jobs 2` within 1.10× of the installed pair.
- Invalid counts and operands keep exiting 64; unreadable input keeps exiting 66.

## Risks

Higher counts raise transient process count, not memory; the scratch directory still holds every page.
