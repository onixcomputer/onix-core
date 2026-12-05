## Why

`mac-pro-json-batch` hardcodes three report lanes. The launcher only wins when lane concurrency covers the document set: measured on generation 125, a 72-document set takes 27.5 ms at three lanes versus 13.7 ms at six, and a 40-document heavy set 46.7 versus 29.4 ms.

## What Changes

- Add `--lanes 1..8` to `mac-pro-json-batch`, defaulting to the qualified three so existing commands, output bytes and CPU bounds are unchanged.
- Pass the lane count to the existing contiguous split; the ordered concatenation, lane pinning and validation stay as shipped.

## Impact

- Affected spec: three-lane JSON reporting.
- Opt-in throughput; the default path keeps its measured bound.
