## Context

Measured on generation 153 with a 1 GiB NUL-separated manifest, five rotations, the launcher's own flags:

| arm | wall | CPU |
|---|---|---|
| plain | 1.343 s | 1.581 s |
| floor 1024 | 1.134 | 1.324 |

Sorted output digests matched (b77366d3b990bcca…).

## Decision

Clamp the sort exec; the preset was the last pinned launcher without the floor, and the exact pair shows 0.84× wall at 0.84× CPU.

## Risks

Partly ordered manifests make the sort quick; the gain is correspondingly small but free.

## Gates

- Output digest identical.
- Wall ≤0.90× and CPU ≤0.90× (measured 0.84× / 0.84×).
