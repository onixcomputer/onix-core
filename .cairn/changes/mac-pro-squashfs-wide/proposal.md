# Wide SquashFS restores

## Why

The restore launcher caps at eight processors on CPUs 4-11. An xz-compressed
image decode is CPU-bound and the machine has sixteen performance cores; on a
381 MiB binary tree image, sixteen processors on both P clusters extract the
same tree in 0.302 s against the installed 0.438 s (0.69x) at 1.02-1.06x CPU.

## What Changes

- Default `--jobs` to 16, accept 1 through 16, and pin to both performance
  banks (`4-11,16-23`) instead of one.
- Keep the 64 MiB cache, strict errors, quiet output and destination checks.

## Impact

- Affected specs: `mac-pro-squashfs-wide` (MODIFIED
  `onix.britton-mac-pro.squashfs-restore`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
