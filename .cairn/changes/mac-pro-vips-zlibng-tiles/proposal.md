# Faster PNG tile pyramids from libvips

## Why

`mac-pro-tiff-png-tiles.opts` writes PNG tiles at zlib level 1 through the
distribution zlib. zlib-ng's level 2 produces slightly smaller PNGs and, on the
same 4096x4096 fixture with 16 vips workers, finishes a DeepZoom pyramid in
about 0.77x the wall time while keeping decoded pixels identical.

## What Changes

- Add `mac-pro-tiff-png-tiles`, which runs the libvips driver under the dynamic
  loader with the zlib-ng compatibility library preloaded and writes tiles at
  compression level 2.
- Keep the existing opts file and driver untouched for callers that do not want
  the preload.

## Impact

- Affected specs: `mac-pro-vips-zlibng-tiles`
- Affected code: `machines/britton-mac-pro/configuration.nix`
