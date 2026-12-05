# Design

## Decision

Parse `--bank 0|1|wide` (default 0). Wide maps the lane taskset to
`lib.concatStringsSep "," performanceBanks`, defaults `lanes=16` unless
`--lanes` was given, and accepts `1..16`; the banked modes keep `1..8`.
Every other step (split, per-lane scratch, ordered cat, fail-closed) is
unchanged.

## Measured

72 documents of 5,000 items, five rotations, lane processes only:

| arm | wall (median) | output |
|---|---|---|
| 8 lanes on 4-11 | 26.0 ms | b5df9131eead430f |
| 16 lanes on both clusters | 21.4 ms (0.82x) | identical |

The installed and staged launchers on the same fixture: 26.9 ms at the banked
default against 19.0 ms with `--bank wide` (0.71x), CPU 0.149 → 0.161 s, output
bytes identical.

## Risks

- Sixteen jq processes are still trivial; memory grows with lane count only by
  per-process baseline.
- Output ordering and bytes are unchanged by construction.
