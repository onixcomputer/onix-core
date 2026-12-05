# Design

## Decision

Set `--threads 8` in `whisper-pair.opts`; one stream per P bank still.

## Measured

base.en JFK fixture, clamp in place, four rotations single and three paired:

| shape | 4 threads | 8 threads | CPU | transcripts |
|---|---|---|---|---|
| one stream on 4-11 | 0.666 s | 0.462 s (0.693x) | 1.08x | identical |
| two streams on both banks | 0.676 s | 0.469 s (0.694x) | 1.08x | identical |

## Risks

- Eight threads per bank saturate each P cluster; a caller that co-schedules
  other work on the same bank sees more contention, which is why the preset
  stays opt-in and bank-explicit.
