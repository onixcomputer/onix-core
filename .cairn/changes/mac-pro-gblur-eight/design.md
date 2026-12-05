# Design

## Decision

Set `-filter_threads 8` in the preset.

## Measured

Taskset 4-11, three rotations per clip:

| clip | four threads | eight threads | framemd5 | RSS |
|---|---|---|---|---|
| 1080p60, 120 frames | 1.180 s | 1.107 s (0.94x) | identical | 163 MB |
| 4K30, 60 frames | 2.306 s | 2.050 s (0.889x) | identical | 531 MB |

CPU rises about 3% at 4K; RSS is unchanged. Atadenoise was measured in the
same pass and eight threads were neutral to 2% slower there, so it stays at
four.

## Risks

- The preset saturates half a bank per filter; callers pairing two blurs still
  have the other bank.
- Frames and sigma are unchanged.
