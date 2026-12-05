# Eight-thread gblur

## Why

The gblur preset still runs four filter threads. Fresh measurements on the live
generation show eight threads complete a 4K30 blur in 2.05 s against 2.31 s
(0.889x) and a 1080p60 blur in 1.11 s against 1.18 s (0.94x), with identical
framemd5 output, 3% more CPU and unchanged peak RSS. The original receipt had
already recorded eight as faster but selected four as the smallest passing
budget.

## What Changes

- `gblur.opts`: `-filter_threads 4` becomes `8`. Sigma and the filter
  expression are unchanged.

## Impact

- Affected specs: `mac-pro-gblur-eight` (MODIFIED `onix.britton-mac-pro.gblur`)
- Affected code: `machines/britton-mac-pro/gblur.opts`
