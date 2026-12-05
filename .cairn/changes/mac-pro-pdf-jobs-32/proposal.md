# More PDF page jobs

## Why

The PDF launcher defaults to 16 page jobs. On a 48-page 1200x1600 fixture the
installed default rendered in 1724.9 ms; 32 jobs rendered the same pages in
1588.4 ms (0.921x) with byte-identical page PNGs. The extra pipelines keep the
efficiency cores busy and smooth the mutool|pnmtopng stages. A 16-page fixture
cannot show this: it is already fully concurrent at 16 jobs.

## What Changes

- Default `--jobs` to 32 and accept 1 through 64.
- Keep the sliding window, render parameters and summary unchanged.

## Impact

- Affected specs: `mac-pro-pdf-jobs-32`
- Affected code: `machines/britton-mac-pro/pdf-png.sh`

## Memory trade

Each unfinished page keeps a rendered PPM (about 100 MB for a 600 dpi
612x792 page) until pnmtopng finishes, so the default doubles peak page-buffer
memory from roughly 1.8 GB to 3.5 GB on large pages. The launcher is
interactive, the machine has 128 GB, and `--jobs` remains the operator's bound.
