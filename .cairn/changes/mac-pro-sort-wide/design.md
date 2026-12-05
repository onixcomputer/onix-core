# Design

## Decision

Parse a leading `--bank 0|wide`; wide uses the both-bank taskset and
`--parallel=4`. The default remains bank 0 with `--parallel=2`, and the
128 MiB buffer plus `-z` are untouched.

## Measured

64 MiB random NUL manifest, 3 rotations:

| arm | wall (median) | CPU | RSS |
|---|---|---|---|
| bank 0, two lanes (installed) | 4.35 s | 7.7 s | 133.8 MB |
| both clusters, four lanes | 3.65 s (0.84x) | 8.8 s | 133.8 MB |
| both clusters, eight lanes | 3.63-3.79 s | 10.0 s | 133.7 MB |

A 128 MiB manifest showed the same 0.84-0.87x. The buffer dominates RSS, so the
memory bound is unchanged; eight lanes only add CPU.

## Risks

- Four lanes use about 1.14x CPU; the default stays the two-lane bank shape.
- Output bytes are identical; only scheduling changes.
