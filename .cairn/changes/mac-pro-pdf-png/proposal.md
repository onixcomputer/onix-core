## Why

MuPDF's serial 600 dpi PNG output takes several seconds per full page. Splitting a page into bands changed pixels on the vector fixture, while rendering multiple full PNGs in parallel exceeded the memory bound.

## What changes

Expose an opt-in Mac Pro command that renders up to two full PDF pages at once and feeds their RGB rows to a native PNG encoder. Use the existing ARM zlib-ng build for the encoder only. Keep general PDF tools, rendering settings, and host policy unchanged.
