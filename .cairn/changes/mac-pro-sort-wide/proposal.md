# Wide manifest sorting

## Why

The manifest sorter pins two parallel lanes to CPUs 4-11. On a 64 MiB random
NUL manifest, four lanes across both performance clusters sort in 3.65 s
against 4.35 s banked (0.84x) at the same 128 MiB buffer and identical RSS;
eight lanes are no faster than four.

## What Changes

- Accept `--bank wide`: both performance clusters with four parallel lanes.
  The default stays bank 0 with two lanes; buffer and arguments are unchanged.

## Impact

- Affected specs: `mac-pro-sort-wide` (MODIFIED `onix.britton-mac-pro.manifest-sort`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
