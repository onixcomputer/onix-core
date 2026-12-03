## Why

Native C/C++ links against many real object archives take time in GNU ld that the Mac Pro's performance cores can reduce with parallel linking.

## What changes

Expose the pinned, wrapped AArch64 `mold` and `ld.mold` under their explicit names. Keep the default linker, Nix toolchains and build resource settings unchanged.
