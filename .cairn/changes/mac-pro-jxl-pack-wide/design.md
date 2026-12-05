# Design

## Decision

Accept `wide` in the pack selector: both P clusters and `--num_threads 16`.
Banked packs keep eight threads; restore already uses sixteen.

## Measured

96 MP JPEG, five rotations:

| pack | wall (median) | archive |
|---|---|---|
| bank 0, 8 threads | 568 ms | sha256 451eb7fc..., 4,373,727 B |
| wide, 16 threads | 534 ms (0.94x) | byte-identical |

## Risks

- Wide saturates both clusters for a few percent; banked packs stay available.
- The archive is byte-identical.
