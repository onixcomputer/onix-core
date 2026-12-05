## Context

Measured on generation 134 with a 24MP JPEG packed losslessly into JXL and restored through the JPEG-reconstruction path, three rotations per arm:

| threads | wall | CPU | peak RSS |
|---|---|---|---|
| 1 | 0.404 s | 0.40 s | 98 MiB |
| 2 (current) | 0.266 | 0.42 | 99 |
| 4 | 0.194 | 0.43 | 100 |
| 8 | 0.165 | 0.52 | 102 |

Every arm reconstructed the original JPEG byte-for-byte.

## Decision

Use eight threads for restores: 0.62× the two-thread wall, 1.25× CPU, 1.03× RSS.

## Gates

- Reconstructed JPEG identical to the source for every rotation.
- Restore wall ≤0.70× the two-thread arm, CPU ≤1.30×, RSS ≤1.10×.
- Bank selection and invalid usage keep their behavior.

## Risks

Restores occupy up to eight decode threads briefly; peak memory grows by a few MiB.
