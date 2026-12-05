## Why

Stock `mac-pro-zstd` runs eight compression workers or four decompress workers unpinned, so the scheduler spreads them over efficiency cores. Pinning to one performance bank cut pack time from 181 to 123 ms and restore from 155 to 102 ms on 512 MiB of incompressible data, at about 55–60% of the CPU.

## Scope

Pin the existing `mac-pro-zstd` preset to bank 0 by default and add an optional `--bank 0|1`. Keep the worker counts, compression level, frame format, stock tools and other presets unchanged.
