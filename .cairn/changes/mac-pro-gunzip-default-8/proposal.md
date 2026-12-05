# Default gzip restores to eight workers

## Why

The installed launcher still defaults to four workers. Its own receipt already
recorded eight workers at 66.2/72.8 ms against 99.5/106.9 ms on a 512 MiB
archive, and a fresh five-rotation run measures 281.5 ms at four against
218.7 ms at eight (0.777x) with byte-identical restores and 1.04x CPU. The
original four-worker default came from a probe whose elapsed values rounded to
0.1 ms, so CPU alone drove the choice.

## What Changes

- Default `jobs=8` in `mac-pro-gunzip-parallel`; the accepted range stays
  `--jobs 1..8` and every other behavior is unchanged.

## Impact

- Affected specs: `mac-pro-gunzip-default-8` (MODIFIED
  `onix.britton-mac-pro.parallel-gzip-restore`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
