## Operator use

For a large file that must remain gzip-compatible, four compressor workers met the performance target while leaving other cores available. To reproduce the qualified placement and preserve the original file:

```bash
(set -o noclobber; systemd-run --scope --slice=macproperformance.slice -- \
  pigz -n -6 -p 4 -c -- artifact.tar > artifact.tar.gz)
```

`gzip` and existing callers are unchanged. A stock gzip reader can decode the result. More workers can improve elapsed time further on an otherwise idle host; do not generalize the measured gain to tiny files, network-limited transfers, or already compressed media.

## Qualification

Create one deterministic tar of built kernel, systemd and FFmpeg artifacts in tmpfs. In the existing performance-core slice, compare stock `gzip` at level 6 with native `pigz` at the same level using 4, 8 and 16 compression workers. Score elapsed compression only. Require a stock-gzip byte-for-byte round trip, at least 3× speedup, and no more than 2% larger output. Keep the smallest passing worker count. Repeat with the installed command after the Clan switch and preserve boot, management, and existing tool and hardware policies.
