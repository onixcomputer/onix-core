## Operator use

Use a trusted local gzip file that will not change while its index is in use. For example, to read 128 KiB at an uncompressed byte offset of 100 MiB (Bash):

```bash
(
  set -euo pipefail
  archive="$PWD/snapshot.gz"
  decoder=/etc/mac-pro-rapidgzip
  mapfile -t build < /etc/mac-pro-gzip-index.opts
  mapfile -t seek < /etc/mac-pro-gzip-ranges.opts
  work=$(mktemp -d)
  "$decoder" "${build[@]}" --export-index "$work/snapshot.gzidx" -- "$archive"
  "$decoder" "${seek[@]}" --import-index "$work/snapshot.gzidx" \
    --ranges '131072@104857600' -- "$archive" > "$work/part.raw"
  [[ $(stat -c %s -- "$work/part.raw") == 131072 ]]
  printf '%s\n' "$work"
)
```

Keep the locally built sidecar in a private directory and reuse it only with the exact unchanged archive. Rebuild if the archive changes; do not import an untrusted sidecar. Index generation tests the full gzip stream, including its CRC. An indexed range read can skip data and does **not** reverify the whole archive or bind the sidecar to it. Use output only after success and check the expected length. Delete partial outputs after failure. Skip index setup for one-off reads, and keep the existing full-restore path for full verification.

## Qualification

Use a 220 MiB package-like fixture made from deterministic FFmpeg library slices plus seeded bytes (GNU gzip), and a 200 MiB deterministic mixed-record fixture (pigz). Read three nonmonotonic late byte ranges in one invocation, alternating indexed and unindexed reads on the same Apple performance cores. Put the gzip sources on internal ext4 and the sidecars and outputs in private tmpfs. For cold trials evict only the disposable source file's pages and confirm zero residency before each read. Warm the same source before each warm trial. Read NVMe sector counters across the command and measure resident source pages before any verification reads. Compare every byte to a raw reference, verify the archives stayed unchanged, and reject a corrupted gzip CRC with the exact index preset.

For both cold fixtures, require at least 80% less physical read traffic and source cache residency than the unindexed control. In both cache states, require indexed median elapsed at most 70% of the unindexed median, worst indexed elapsed within 5% of that median, median CPU at most 55% of the control, and peak RSS at most 256 MiB. Require the sidecar to be at most 3% of the archive, with index setup at most 384 MiB peak RSS and amortized within 12 requests. Repeat using the exact built presets and after Clan activation.
