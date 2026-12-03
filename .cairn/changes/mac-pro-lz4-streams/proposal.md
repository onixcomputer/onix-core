## Why

The locked CMake build of the LZ4 CLI is single-threaded on Linux even though the source includes a multithreaded encoder. Large scratch archives can use more of the M2 Ultra's CPU cores without changing the LZ4 format.

## What changes

Expose a Mac Pro-only, bounded LZ4 stream command. Enable the pinned CLI's existing thread support for encoding and keep the stock decoder for restore. Leave shared libraries, global defaults, boot, and existing compression commands unchanged.
