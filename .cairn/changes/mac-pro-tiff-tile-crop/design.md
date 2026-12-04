## Operator use

For a trusted single-page, top-left, tiled TIFF with unsigned 16-bit grayscale or contiguous RGB samples, use this Bash recipe. The four crop arguments are zero-based left, top, width and height, in pixels:

```bash
(
  set -euo pipefail
  source="$PWD/archive.tif"
  [[ -f $source ]]
  mapfile -t opts < /etc/mac-pro-tiff-crop.opts
  work=$(mktemp -d)
  /etc/mac-pro-tiff-crop/vips "${opts[@]}" "$source[access=random,fail-on=warning]" \
    "$work/crop.tif[compression=none]" 5639 4021 833 579
  printf '%s\n' "$work/crop.tif"
)
```

Use a source path without square brackets (libvips uses brackets for file options). Use the output only after success. The recipe writes an uncompressed TIFF in a fresh directory; it is not a general metadata, GeoTIFF transform, or multi-page conversion workflow. The benefit is for small regions in tiled inputs, not full restores or strip-organized files.

## Qualification

Use a tiled 8192×6176 Zstandard RGB image and a tiled 9216×6184 Deflate grayscale image, both unsigned 16-bit, with 256×256 tiles and deterministic sample data. Compare independent small crops crossing tile boundaries with `tiffcrop` on one Apple performance-core bank. Store fixtures on internal ext4 and outputs in private RAM. Confirm zero file residency just before cold trials, fully warm the source for separate warm trials, and measure Apple NVMe sectors and source residency before verifying output. Compare every cropped sample to the original raw reference and check dimensions, band count, sample format and resolution. Reject an out-of-bounds crop and verify the source is unchanged.

Require at least 80% lower cold read traffic and cache residency, at least 50% lower median elapsed and 45% lower median CPU time in both cache states, worst crop elapsed at most 70% of the baseline median, and peak RSS at most 128 MiB and at least 20% below the baseline. Repeat with a staged link named `vips` to the exact built executable and the exact option bytes, and again with the installed paths after Clan activation. The executable name matters because libvips dispatches on it.
