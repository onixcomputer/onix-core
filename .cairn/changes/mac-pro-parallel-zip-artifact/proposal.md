## Why

Use the Mac Pro's existing ARM-optimized pigz build to pack large individual artifacts into standard ZIP while leaving the original files intact. Two workers beat serial packing without materially increasing output size.

## What changes

Expose one opt-in argument file for single-file Deflate ZIP creation. Do not change normal ZIP or gzip defaults, add an archiver, or ship the rejected multi-file settings.
