## Why

The clamp sweep reaches the last two stream presets: the PDF page pool and the parallel gunzip. The PDF renderer finishes 8% sooner on an eight-page 600-DPI document, and the verified gunzip saves 40% of its CPU with a smaller wall gain.

## What Changes

- Set the 1024 uclamp floor on the PDF rasterizer's own shell (pages inherit it) and wrap the gunzip exec in `uclampset -m 1024`.
- Page pool size, worker count, validation and output bytes are untouched.

## Impact

- Affected specs: bounded PDF rasterization and parallel gzip restore.
- Both presets run at the measured clamped shape.
