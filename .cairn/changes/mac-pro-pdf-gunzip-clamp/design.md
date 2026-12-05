## Context

Measured on generation 146, three rotations per arm, `uclampset -m 1024 --` wrapping each launcher:

| preset | plain | floor 1024 |
|---|---|---|
| PDF, 8 pages at 600 DPI | 0.589 s / 4.55 s CPU | 0.545 / 4.38 |
| gunzip, 512 MiB with `--jobs 8` | 0.325 / 0.94 | 0.293 / 0.56 |

Page sets and restored bytes are re-verified below.

## Decision

Clamp both. PDF gains mostly from performance-core placement of its page workers; gunzip gains CPU because rapidgzip's threads stay at high frequency.

## Gates

- PDF page fingerprints and total bytes identical; wall ≤0.96× and CPU ≤0.99×.
- Gunzip restored digest identical; wall ≤0.98× and CPU ≤0.70× (probe saw 0.90× wall and 0.59× CPU; the exact pair 0.96× and 0.60×).
- Existing rejection codes and pool semantics unchanged.

## Risks

The floor holds performance cores high for the job; measured CPU does not rise on either preset.
