## Context

Measured on generation 152, three rotations per arm, the launchers' exact commands at 4K:

| pair | plain | floor 1024 |
|---|---|---|
| x264 4K8 ×2 | 0.358 s / 3.04 s CPU | 0.320 / 2.90 |
| AV1 4K10 ×2 | 1.765 / 17.03 | 1.617 / 16.06 |

Sizes matched exactly; a separate pair-level probe at 1080 showed 2.9% for x264 and neutrality for AV1.

## Decision

Clamp both pair launchers, matching the singles and the other three pairs.

## Gates

- x264 pair at 4K: size and PSNR within bounds, wall ≤0.95× and CPU ≤1.0×.
- AV1 pair at 4K: bytes equivalent by size/PSNR, wall ≤0.95× and CPU ≤0.97×.
- 1080 controls stay within 1.02× wall; validation codes unchanged.

## Risks

The floor holds performance cores high for the pair's duration; measured CPU falls.
