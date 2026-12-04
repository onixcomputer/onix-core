## Operator use

For a trusted single-page, top-left, tiled TIFF with unsigned 16-bit grayscale or contiguous RGB samples, use the installed preset when both Mac Pro performance-core banks are available:

```bash
(
  set -euo pipefail
  source="$PWD/archive.tif"
  [[ -f $source ]]
  mapfile -t opts < /etc/mac-pro-tiff-png-tiles.opts
  work=$(mktemp -d)
  taskset -c 4-11,16-23 /etc/mac-pro-tiff-crop/vips "${opts[@]}" \
    "$source[access=random,fail-on=warning]" "$work/image"
  printf '%s\n' "$work"
)
```

Use paths without square brackets. Use the output only after success; a failed export can leave partial files. `image_files/0/` contains a zero-based `column_row.png` grid of 512-pixel tiles, with the right and bottom edges left at their original clipped sizes. Blank tiles are included. `image.dzi` records geometry, not a complete multiresolution viewer pyramid. This exports samples and does not preserve application, color-profile or geospatial metadata. Use the single-region crop preset for a small subset instead.

## Qualification

Compare four and eight concurrent installed one-region crops at a time against `dzsave` on Avalanche CPUs 4–11 and 16–23, with a warm source on internal ext4 and PNG outputs in private RAM. Use 4097×3073 Zstandard RGB and 3605×2587 Deflate grayscale TIFFs, each with 256-pixel input tiles, an all-zero output tile and partial edges. Both paths use the same 16-bit noninterlaced PNG settings. Independently decode and compare every sample, tile dimension and grid position; check PNG CRCs, the descriptor, blank tiles, source integrity and truncated-input failure for the exact preset.

Against four crop processes, require at least 50% lower median elapsed time and 35% lower summed CPU time on both fixtures, worst elapsed at most 65% of the baseline median, no more than 5% larger total PNG bytes, and peak export RSS no higher than 256 MiB. Also require at least 10% lower median elapsed than eight crop processes. Recheck the exact built option bytes and the installed invocation.
