# Design

## Decision

New `mac-pro-tiff-png-tiles` shell application: `uclampset -m 1024`, then
`ld-linux --preload <zlib-ng libz.so.1> vips --vips-concurrency=16 ... dzsave
--suffix=.png[compression=2,...]`. The existing opts file stays at level 1 for
direct vips use.

## Measured

Three rotations on a 4096x4096 RGB fixture with 16 workers:

| arm | wall (median) | tile bytes |
|---|---|---|
| zlib 1 (installed) | 0.475 s | 29,024,298 |
| zlib-ng 1 | 0.269 s | 45,598,018 (+57%) |
| zlib-ng 2 | 0.369 s | 28,751,872 (-0.9%) |
| zlib-ng 3 | 0.460 s | 26,232,283 (-9.6%) |

Level 2 is the only point that is both faster and no larger; level 1 trades size
for speed and level 3 gives up the wall gain.

## Risks

- zlib-ng's deflate bytes differ from zlib's; the gate compares decoded pixels
  and .dzi metadata, not PNG bytes.
- The preload is a no-op if libpng resolves zlib through another soname; the
  launcher still renders correctly, only without the speedup, and the installed
  ...`/etc/mac-pro-tiff-png-tiles.opts` path remains.
