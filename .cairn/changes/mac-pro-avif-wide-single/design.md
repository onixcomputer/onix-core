# Design

## Decision

Add `wide` to the `--bank` case: both P clusters, `jobs=16`; banked modes keep
`jobs=8`. The tile layout, depth, speed and lossless flags are untouched.

## Measured

4K fixtures, five rotations, avifenc throughput only:

| fixture | bank 0 (8 jobs) | wide (16 jobs) | bytes |
|---|---|---|---|
| 8-bit | 590 ms | 578 ms (0.979x) | identical |
| 10-bit | 719 ms | 701 ms (0.976x) | identical |

The exact launcher pair is the receipt.

## Risks

- Wide saturates both clusters for a few percent; the default stays bank 0.
- Output is byte-identical, so no quality or size trade.
