## Why

`mac-pro-pdf-png` renders pages in fixed pairs at 600 DPI, so a multi-page PDF uses at most two of the eight bank CPUs even though both mutool and pnmtopng stream and hold only small buffers. Measured on a 24-page fixture, eight concurrent pages finish in a quarter of the paired time with the same CPU and identical PNGs.

## What Changes

- Add `--jobs 1..8` to the rasterizer, defaulting to the qualified pair so existing commands and output bytes are unchanged.
- Replace the fixed two-page wave loop with a bounded worker pool driven by that count.

## Impact

- Affected spec: bounded PDF rasterization.
- Opt-in throughput with flat measured CPU and memory; the default path keeps its existing shape.
