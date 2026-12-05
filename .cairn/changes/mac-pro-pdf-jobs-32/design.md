# Design

## Decision

Default `jobs=32`, accept `[1-9]|[1-5][0-9]|6[0-4]`, update the usage text.

## Measured

48-page 1200x1600 fixture, five rotations, clamp in place, launcher to launcher:

| jobs | wall (median) | bytes |
|---|---|---|
| 16 (installed) | 1724.9 ms | 41,501,184 |
| 32 | 1588.4 ms | 41,501,184 |

The pre-built emulation of the same pipeline measured 1804.3 vs 1602.7 ms; the
real-launcher pair is the receipt. A 3-rotation screen at 48 pages showed 64/96
jobs (all pages concurrent) landing within noise of each other, so 32 keeps
memory bounded while capturing the gain.

## Risks

- Peak page-buffer memory roughly doubles (documented above); `--jobs` bounds it.
- Page order and bytes are unchanged; only scheduling changes.
