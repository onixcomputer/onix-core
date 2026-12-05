# Design

## Decision

Default `jobs=32`, accept `[1-9]|[12][0-9]|3[0-2]`.

## Measured

6 GiB sweep, 64 files, three rotations each:

| jobs | wall (median) | CPU |
|---|---|---|
| 8 (installed) | 0.521 s | 3.87 s |
| 16 | 0.250 s | 3.62 s |
| 32 | 0.179 s | 3.40 s |
| 48 | 0.186 s | 3.49 s |
| 64 | 0.187 s | 3.45 s |

Wall bottoms out at 32; more workers only oversubscribe.

The installed and staged launchers on the same 6 GiB sweep: 0.366 s at eight
against 0.202 s at 32 (0.552x) with CPU unchanged at 2.83 s and byte-identical
manifests. The extra launcher overhead (index emission, scratch publication)
explains the gap from the raw xargs screen.

## Risks

- More concurrent `sha256sum` processes (each ~1-2 MiB RSS) and more open
  files at once; both are trivial for the qualified sweeps.
- Output order and bytes are unchanged.
