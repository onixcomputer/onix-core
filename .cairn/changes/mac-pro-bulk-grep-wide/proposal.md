# Wide bulk search

## Why

The explicit-file search pins to CPUs 4-11 and runs three ripgrep threads. On a
3 GiB text sweep, sixteen threads across both performance clusters finish in
55 ms against 153 ms at three banked threads (0.36x), with the same 24 matched
paths. Eight threads on one bank reach only 104 ms.

## What Changes

- Accept `--bank 0|1|wide`: banked modes keep the existing three threads;
  `wide` pins to both performance clusters and uses sixteen threads.
- Default bank stays 0; literal and file validation are unchanged.

## Impact

- Affected specs: `mac-pro-bulk-grep-wide` (MODIFIED `onix.britton-mac-pro.bulk-grep`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
