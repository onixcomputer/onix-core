# Wide defaults for the single-file batch tools

## Why

Three single-file launchers still default to their narrow bank shapes even
though their measured wide modes are strictly better with byte-identical
output: JSON 16 lanes 0.71x, bulk-grep 16 threads 0.42x, and manifest sort four
lanes 0.83-0.84x. None of the three has a pair launcher; the bank selectors
remain for callers that want isolation.

## What Changes

- `mac-pro-json-batch` defaults to `--bank wide` (sixteen lanes).
- `mac-pro-bulk-grep` defaults to `--bank wide` (sixteen threads).
- `mac-pro-manifest-sort` defaults to `--bank wide` (four lanes).
- Explicit `--bank 0`/`--bank 1` keep the old shapes; buffers and bounds are
  unchanged.

## Impact

- Affected specs: `mac-pro-wide-defaults` (MODIFIED `json-batch`,
  `bulk-grep`, `manifest-sort`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
