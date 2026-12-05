# Raise the PDF page concurrency

## Why

The PDF launcher defaults to eight page jobs. A 16-page 1200x1600 PDF runs in
1175 ms at 8 jobs and 588.94 ms at 16 jobs under the clamp, because each page's
mutool|pnmtopng pipeline is mostly serial and eight pipelines leave the
P-cores half idle. Sixteen jobs keeps every performance core busy and
produces byte-identical page PNGs.

## What Changes

- Default `--jobs` to 16 and accept the measured cap 16.
- Keep the sliding-window barrier, the 600 dpi render, the zlib-ng delegation and the summary line unchanged.

## Impact

- Affected specs: `mac-pro-pdf-jobs`
- Affected code: `machines/britton-mac-pro/pdf-png.sh`
