## Operator use

For a trusted, unencrypted local PDF, render every page to a fresh private directory under the working directory:

```bash
output=$(taskset -c 4-11 /etc/mac-pro-pdf-png "$PWD/drawing.pdf") &&
  printf '%s\n' "$output"
```

The directory contains `page-1.png`, `page-2.png`, etc., at 600 dpi in 8-bit sRGB. Publish it only on success. The input stays unchanged. `taskset` is optional; the benchmark used one existing Avalanche bank and the mask does not reserve those cores. Use ordinary MuPDF when you need other resolutions, color profiles, or page selections.

One full page is rendered per worker, without banding. Each worker pipes PNM to Netpbm rather than holding another full PNG raster. The encoder uses Paeth prediction and level 4 DEFLATE, with the locked zlib-ng compatibility library preloaded into **that encoder only** by the native loader. There is no global library override.

## Qualification

Use two deterministic three-page US-letter PDFs: complex vector shapes with transparency and text, and a grayscale scan with color overlays. Compare with serial MuPDF PNG output on the same eight performance cores in private RAM scratch. Compare decoded RGB bytes, page numbers, dimensions and physical resolution, assert sRGB signaling for the new files, and verify the source stays unchanged. Exercise bad input and failure cleanup with the exact launcher.

Require at least 25% lower median elapsed time for each document and worst candidate elapsed at most 85% of the control median. Allow up to 18% higher aggregate CPU time and 10% more PNG bytes, with peak summed RSS at most 320 MiB on these fixtures. Repeat with the exact built command and after Clan activation.
