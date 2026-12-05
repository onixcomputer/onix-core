# Design

## Decision

Change the default from four to eight workers. The ceiling, flags, validation
and verification are untouched.

## Measured

512 MiB text archive, five rotations, clamp in place, installed launcher:

| jobs | wall (median) | CPU | peak RSS |
|---|---|---|---|
| 4 (installed default) | 281.5 ms | 0.95 s | 446 MiB |
| 8 | 218.7 ms | 0.99 s | 1020 MiB |

Both arms reproduced the source SHA-256 every rotation. The earlier receipt's
live 512 MiB run measured 99.5 vs 66.2 ms with 86 vs 145 MiB; absolute RSS
depends on the archive's content, and the change documents the increase rather
than hiding it.

## Risks

- Restores use more linear memory with more workers (up to about 1 GiB on this
  fixture); the explicit `--jobs` bound remains for constrained callers.
