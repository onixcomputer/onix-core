## Operator use

Use Bash for a trusted single-page unsigned 16-bit chunky RGB still and a consumer that explicitly supports Zstandard TIFF:

```bash
mapfile -t opts < /etc/mac-pro-tiff-zstd.opts && out=$(mktemp -d) &&
  /etc/mac-pro-tiffcp "${opts[@]}" ./input.tif "$out/output.tif" &&
  printf '%s\n' "$out/output.tif"
```

Use a fresh output path because `tiffcp` can overwrite. The preset writes little-endian ClassicTIFF, 64-row strips, horizontal predictor 2 and Zstandard level 3, with a libtiff allocation bound. This is a lossless pixel repack, not a promise to preserve all private or application metadata. Keep Deflate for readers that do not support Zstandard or workflows that require a different TIFF layout.

## Qualification

Compare four alternating runs per arm using 3072×2049 textured and 2500×1801 line-art 16-bit RGB inputs in private tmpfs on Avalanche CPU 16. Match little-endian layout, strip size and predictor, using libdeflate level 6 vs Zstandard level 3. Require at least 25% lower median encode elapsed and CPU time, at most 10% higher median decode elapsed and CPU time, at most 5% extra TIFF bytes and no more than 32 MiB additional peak RSS within 128 MiB total. Restore with libtiff, independently parse the uncompressed IFD and all strips, and require the original pixel digest, geometry, sample depths, RGB/planar tags, orientation and resolution. Require repeatable output per mode and an unchanged input. Repeat with the exact built and installed option file.
