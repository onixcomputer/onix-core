## Context

Measured on generation 147 under the 1024 clamp, three rotations per arm:

| source | four-frame pool | eight frame threads |
|---|---|---|
| 1080p8, 96 frames | 0.924 s / 6.81 s CPU | 0.682 / 7.81 |
| 1080p10, 48 frames | 0.628 / 4.35 | 0.495 / 4.91 |
| 1200p8, 60 frames | 0.689 / 4.80 | 0.519 / 5.51 |
| 1440p8, 60 frames | 1.010 | 0.693 (t12 0.686) |
| 4K10, 24 frames | 1.284 | 0.863 (t12 0.864) |

Sizes differ by one byte; source PSNR is unaffected.

## Decision

Always use `-threads:v 8` and delete the height probe. t12 ties at 1440p and 4K but adds risk at small frames, so the single measured shape stays.

## Gates

- 1080p8, 1080p10 and 1200p8: wall ≤0.85× the previous pool shape, size within 0.5%, PSNR within 0.3 dB.
- 1440p8 and 4K10: wall ≤1.05× the previous shape.
- Paired 1080p renders ≤0.95× the previous pair (measured 0.902×) with per-file size within 0.5% and PSNR within 0.3 dB.
- Argument, bank, input and output validation unchanged; the missing-height rejection is removed with the probe.

## Risks

Eight frame threads use more CPU than the pool at small frames and raise peak RSS about 40% (pair 638 → 906 MiB) as the frame window deepens; wall time is the qualified objective, as in the original height tuning.
