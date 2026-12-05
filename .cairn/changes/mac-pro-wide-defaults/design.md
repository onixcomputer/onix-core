# Design

## Decision

Flip the three launchers' defaults to their wide shapes; explicit bank
selectors restore the previous behavior. No code paths, buffers or bounds are
touched.

## Measured (from the wide-mode receipts)

| launcher | previous default | wide default | bytes |
|---|---|---|---|
| JSON, 72 docs | 26.9 ms | 19.0 ms (0.71x) | identical |
| bulk-grep, 3 GiB | 147.3 ms | 61.7 ms (0.42x) | same set |
| manifest sort, 64 MiB | 373.4 ms | 302.5 ms (0.81x) | identical |

The exact launcher pair with defaults is the receipt.

## Risks

- Ad-hoc concurrent runs without an explicit bank now share all clusters; the
  pair/selector paths remain for isolation.
- Memory bounds are unchanged (sort RSS stays at the 128 MiB buffer).
