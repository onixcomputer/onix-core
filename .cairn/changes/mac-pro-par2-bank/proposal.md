## Why

par2cmdline-turbo runs its Reed-Solomon work with as many threads as the host detects, which spreads them over efficiency cores. Pinning to one performance bank kept creation wall time the same and cut CPU by about 35% on a 256 MiB fixture.

## Scope

Add one opt-in Mac-only wrapper that forwards par2 arguments through a bank pin. Keep stock par2, the PAR2 preset, other launchers, CPU policy and boot unchanged.
