# Design

## Decision

Add `wide` to the `--bank` case, mapping to
`lib.concatStringsSep "," performanceBanks` (4-11,16-23). The default remains
bank 0; no other flag or the pair launcher changes.

## Measured

Three rotations per fixture, preset veryfast CRF 23:

| fixture | bank 0 | wide | CPU | size | PSNR |
|---|---|---|---|---|---|
| 1080p 240 frames | 790 ms | 487 ms (0.617x) | 1.06x | +1.57% | 42.695 → 42.707 |
| 4K 90 frames | 1058 ms | 660 ms (0.624x) | 1.06x | +2.92% | 42.555 → 42.576 |

The larger pools redistribute CRF bytes slightly; per-byte efficiency is
unchanged and source-referenced quality is marginally higher.

## Risks

- `--bank wide` saturates both clusters; callers running two jobs concurrently
  should use the pair launcher or explicit `--bank 0|1`.
- Output size grows up to 3% at equal CRF; documented and bounded.
