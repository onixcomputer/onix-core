## Operator use

For new local archives that will need repeated byte-range reads, use this Bash recipe. It writes the archive and its `.gzi` index together and leaves the source unchanged:

```bash
(
  set -euo pipefail
  source="$PWD/snapshot.raw"
  [[ -f $source ]]
  bgzip=/etc/mac-pro-bgzip
  mapfile -t pack < /etc/mac-pro-bgzf-pack.opts
  work=$(mktemp -d)
  archive="$work/snapshot.gz"
  index="$archive.gzi"
  "$bgzip" "${pack[@]}" -I "$index" -- "$source" > "$archive"
  "$bgzip" -d -c -I "$index" -b 104857600 -s 131072 -- "$archive" > "$work/part.raw"
  [[ $(stat -c %s -- "$work/part.raw") == 131072 ]]
  printf '%s\n' "$work"
)
```

The read example extracts 128 KiB at a 100 MiB uncompressed offset; choose a range that fits the source. Use a fresh private directory, and publish the archive and index only after successful packing. Keep the `.gzi` paired with the exact unchanged archive and use only a trusted pair. A range read does not verify skipped blocks; use `bgzip -t` or `gzip -t` for a whole-file integrity check. A full restore works with `gzip -dc`. Do not use `.gzi` for ordinary gzip files; keep the rapidgzip presets for those.

## Qualification

Compare two, four and eight BGZF workers at level 3 with native four-worker `pigz` at level 3 plus the existing verified rapidgzip index pass. Use deterministic 220 MiB library slices and 200 MiB mixed records on the same Apple performance-core bank in private tmpfs. Use three nonmonotonic byte ranges and compare to raw references. Match full restores with both readers, rebuild the `.gzi` byte-for-byte, verify the source digest, and require the exact preset to reject a bad block CRC. The pack timing ends when both outputs are written; the separate whole-file integrity checks are outside the timing.

Require at least 20% lower median archive-plus-index time and 40% lower median range-read time on both fixtures, at most 10% higher preparation CPU and archive size, peak RSS at most 128 MiB while preparing and 64 MiB while reading, and sidecars at most 0.1% of archive size. Bound worst indexed preparation to 105% of the control median and worst indexed read to the control median. Repeat using the exact built options and after the Clan switch.
