## Context

Measured on generation 145, five rotations per arm, `uclampset -m 1024 --` wrapping each preset:

| preset | plain | floor 1024 |
|---|---|---|
| zstd pack, 1 GiB | 0.225 s / 0.81 s CPU | 0.202 / 0.67 |
| zstd restore, 1 GiB | 0.195 / 0.45 | 0.184 / 0.35 |
| SHA-256, 32 × 32 MiB | 0.234 / 0.86 | 0.136 / 0.51 |
| JSON, 72 × 5,000 items | 0.116 / 0.30 | 0.077 / 0.22 |

All outputs are byte-identical by construction of the presets and are re-verified below.

## Decision

Clamp all four paths. The JSON lane pool and SHA batch win from performance-core placement plus frequency; Zstandard gains from frequency alone.

## Gates

- SHA manifests and JSON reports byte-identical; Zstandard archives and restored bytes identical.
- SHA wall ≤0.75×; JSON wall ≤0.85×; zstd pack ≤0.95× and restore ≤0.98×; CPU ≤0.95× on each (measured 0.82, 0.82, 0.61 and 0.90).
- Rejections and ordering keep their behavior.

## Risks

The floor biases scheduling to performance cores for the preset's duration; measured CPU falls on every path.
