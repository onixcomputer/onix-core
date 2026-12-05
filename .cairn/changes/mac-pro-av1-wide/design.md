# Design

## Decision

Add `wide` to the AV1 `--bank` case: cpus are both performance banks and
`-svtav1-params lp=8:pin=1`. The `0`/`1` arms keep `lp=4:pin=1` and the
default stays bank 0.

## Measured

Three rotations per fixture:

| fixture | bank 0 | wide | size | decoded frames |
|---|---|---|---|---|
| 1080p 120 frames | 1444 ms | 1320 ms (0.915x) | 3,458,325 both | framemd5 identical |
| 4K 48 frames | 2285 ms | 2068 ms (0.905x) | 4,938,304 both | size identical |

CPU +6% on both fixtures. SVT's bitstream metadata differs but the decoded
frames hash identically.

## Risks

- `wide` saturates both clusters; callers running two jobs concurrently should
  use the pair launcher or explicit banks.
- The gain is modest; this is an additive mode, not a default change.
