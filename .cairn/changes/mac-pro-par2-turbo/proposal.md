## Why

PAR2 recovery records let an archive survive a bounded amount of missing or damaged data. The pinned AArch64 Turbo encoder makes standard recovery volumes much faster to create on the M2 Ultra than stock par2cmdline.

## What changes

Install the pinned SIMD-capable PAR2 toolkit on `britton-mac-pro` only. Keep archive formats, existing commands, boot and hardware policies unchanged. Document a two-worker resource budget and verify cross-repair with stock PAR2.
