## Why

JPEG coefficient rotation avoids decoding and recompressing entire large pictures. It is faster for aligned JPEG derivatives and does not regenerate quantized samples.

## What changes

Expose only the signed native jpegtran binary on the Mac Pro, with an explicit lossless derivative recipe. Leave storage, existing image workflows, and image defaults unchanged.
