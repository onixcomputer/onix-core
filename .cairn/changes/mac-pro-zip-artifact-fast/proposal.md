# Faster artifact ZIPs with zlib-ng pigz

## Why

The installed `zip-artifact.opts` preset is used with the distribution pigz (zlib).
The Mac Pro already ships `mac-pro-pigz-fast` (pigz 2.8 over zlib-ng), and at the
same preset flags it packs a 512 MiB text artifact in about 0.48x the wall time
(+0.10% bytes) and a mixed text/binary artifact in 0.70x (+0.01% bytes), with
valid standard Deflate members.

## What Changes

- Add `mac-pro-zip-artifact`, which writes a single-member standard ZIP with
  `mac-pro-pigz-fast` and the same `-K -6 -p 2 -c` flags as the installed preset.
- Keep `zip-artifact.opts` and the distribution pigz untouched.

## Impact

- Affected specs: `mac-pro-zip-artifact-fast`
- Affected code: `machines/britton-mac-pro/configuration.nix`
