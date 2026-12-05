## Context

Measured on generation 149 with a 24MP JPEG, five rotations per arm, the launcher's exact ffmpeg command:

| arm | latency | CPU | output |
|---|---|---|---|
| plain | 0.123 s | 0.126 s | 01ac52e5fbd28bf2… |
| floor 1024 | 0.082 | 0.083 | 01ac52e5fbd28bf2… |

## Decision

Clamp the thumbnail exec. The gain comes from performance-core placement and frequency; the process is too short and unpinned for the default floor.

## Gates

- Output byte-identical to the unclamped command.
- Latency ≤0.75× and CPU ≤0.75×; input validation unchanged.

## Risks

The floor holds performance cores high for the ~80 ms job.
