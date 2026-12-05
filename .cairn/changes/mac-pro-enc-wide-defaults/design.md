# Design

## Decision

Flip the defaults of `x264`, `av1`, `avif` and `jpeg-xl pack` to their wide
shapes; every explicit bank selector restores the previous behavior.

## Measured (from the wide-mode receipts)

| launcher | bank | wide default | output |
|---|---|---|---|
| x264 1080p / 4K | 779 / 1058 ms | 484 / 657 ms (0.62x) | +1.6-2.9% bytes, PSNR +0.01 dB |
| AV1 1080p / 4K | 1540 / 2414 ms | 1327 / 2074 ms (0.86x) | identical size and frames |
| AVIF 4K 8/10-bit | 592 / 720 ms | 579 / 700 ms (0.98x) | byte-identical |
| JXL 96 MP pack | 570 ms | 535 ms (0.94x) | byte-identical |

## Risks

- A default single encode now occupies both clusters; pair launchers or
  explicit `--bank 0|1` keep isolation for concurrent work.
- x264's wide stream is 1.6-2.9% larger at equal CRF; measured PSNR is slightly
  higher.
