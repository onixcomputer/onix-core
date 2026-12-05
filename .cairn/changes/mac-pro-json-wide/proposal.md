# Wide JSON batches

## Why

The JSON batch pins its jq lanes to CPUs 4-11 and caps at eight. A 72-document
run of 5,000-item arrays takes 26.0 ms at eight banked lanes and 21.4 ms at
sixteen lanes across both performance clusters (0.82x) with identical compact
output. `jq` is single-threaded per document, so the extra lanes are independent
work.

## What Changes

- Accept `--bank wide`, which pins lane processes to both performance clusters
  and defaults to sixteen lanes; `--bank 0|1` keep eight-lane defaults and the
  `1..8` cap. Default bank stays 0.

## Impact

- Affected specs: `mac-pro-json-wide` (MODIFIED `onix.britton-mac-pro.json-batch`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
