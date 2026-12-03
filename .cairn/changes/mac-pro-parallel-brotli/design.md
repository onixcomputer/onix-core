## Operator use

Run two separate inputs into a fresh output directory from Bash:

```bash
if out=$(mktemp -d); then
  /etc/mac-pro-brotli -q 5 -w 22 -c ./first.asset > "$out/first.br" &
  first=$!
  /etc/mac-pro-brotli -q 5 -w 22 -c ./second.asset > "$out/second.br" &
  second=$!
  ok=1
  wait "$first" || ok=0
  wait "$second" || ok=0
  [ "$ok" -eq 1 ] && printf '%s\n' "$out"
fi
```

Both jobs must succeed before publishing either output. Brotli's stream does not contain an integrity checksum; use an external content digest when integrity matters. `/etc/mac-pro-brotli -d -c ./first.br` restores bytes to stdout. This uses two cores for independent files, not multiple threads within one stream. The recipe does not require affinity or change how any service compresses assets.

## Qualification

Compare six alternating serial, concurrent unpinned and separate Avalanche-core pairs on private tmpfs. Use two tars of pinned FFmpeg libraries and two deterministic generated JavaScript assets. Match quality 5 and a window of 22 in all arms. Require at least 35% lower median pair wall time, no more than 10% higher summed process CPU, and summed peak RSS within 15% of the serial sum and below 512 MiB for the selected concurrent path. Require identical compressed bytes, exact full binary restoration, detection of truncation and unchanged inputs. Repeat with the exact signed build and after the Clan switch.
