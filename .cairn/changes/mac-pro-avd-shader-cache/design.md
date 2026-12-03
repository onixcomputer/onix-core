## Operator use

Pass the libplacebo-led graph with `--shader-cache FILTER` instead of `-vf`. For an HDR10 input readable by the transient media user:

```bash
(set -o noclobber; mac-pro-avd-run --shader-cache "$(cat /etc/ffmpeg-asahi/pq-to-bt709.filter)" \
  --av1-preview -i /path/to/hdr-input.mkv > preview.mkv)
```

The option can prefix either preview preset or a raw invocation with one output to `pipe:1`. The launcher supplies the graph's cache path; do not provide a second `-vf` or an existing `shader_cache` option. A first run on each decoder fills that decoder's cache. Jobs without the flag use the ordinary uncached path.

Systemd keeps the per-slot directories private to their dynamic users. Mesa has a 32 MiB cache budget per slot; tmpfiles ages out old cache entries after seven days. No home directory, network, or other new writable path is granted. Cache contents are expendable and are not preview outputs.

## Qualification

Compare four rotated pairs of short SDR and HDR10 hardware decode and GPU-filter runs. Require byte-identical frame digests, a first-frame median at least 12% and 15 ms lower in both warmed-cache arms, and no more than 5% slower completion. Qualify the exact launcher on both decoder slots, retain private paths and unchanged preview preset output, and repeat the checks after the Clan switch.
