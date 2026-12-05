## Why

Generation 128 exposed `--jobs 1..8` on the PDF rasterizer but kept the legacy two-page default. The measured cost of eight pages is nil: both mutool and pnmtopng stream, so peak RSS and aggregate CPU stay flat while a 24-page 600-DPI document renders in a quarter of the time. Leaving the default at two keeps that win behind a flag nobody has to know about.

## What Changes

- Default `--jobs` to eight; the flag still accepts 1..8 for callers that want the old pacing.
- No command, byte or validation contract changes beyond the default count.

## Impact

- Affected spec: bounded PDF rasterization.
- Multi-page renders get the qualified eight-page wall time by default.
