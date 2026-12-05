# Design

## Decision

Set `-@ 24` in the preset; the tool auto-detects all CPUs otherwise.
Range reads are unaffected because the archive bytes are identical.

## Measured

1 GiB text fixture, level 3, three rotations:

| workers | wall (median) | CPU | archive |
|---|---|---|---|
| 4 (installed) | 0.827 s | 2.99 s | 106,224,216 B, f21b7b10 |
| 8 | 0.661 s (0.79x) | 4.04 s | identical |
| 16 | 0.547 s (0.66x) | 5.50 s | identical |
| 24 | 0.480 s (0.58x) | 5.52 s | identical |

24 is strictly better than 16: same CPU, 12% less wall.

## Risks

- CPU use roughly doubles; the preset stays a pack-time choice, not a service.
- Archive and index bytes are unchanged, so indexed reads, restores and CRCs
  are unaffected.
