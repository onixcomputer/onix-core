## Operator use

Use two trusted 8-bit RGBA sources and a fresh directory. Run the jobs concurrently on the Mac Pro:

```sh
if out=$(mktemp -d); then
  taskset --cpu-list 4-11 /etc/mac-pro-cwebp -quiet -lossless -exact -m 4 -q 75 -mt \
    -o "$out/first.webp" './first.pam' &
  a=$!
  taskset --cpu-list 16-23 /etc/mac-pro-cwebp -quiet -lossless -exact -m 4 -q 75 -mt \
    -o "$out/second.webp" './second.pam' &
  b=$!
  ok=1
  wait "$a" || ok=0
  wait "$b" || ok=0
  [ "$ok" -eq 1 ] && printf '%s\n' "$out"
fi
```

The lossless exact mode retains the RGB values even where alpha is zero. This verifies pixels, not metadata preservation. The masks separate the two jobs from each other; they do not reserve cores. Most of the gain comes from running both files at once; the measured unpinned control had similar throughput.

## Qualification

Measure four alternating 1080p and 4K RGBA pairs in private RAM, with nonzero RGB under transparency and multiple alpha levels. Compare serial, unpinned parallel and separate-bank parallel with identical native flags. Require at least 30% less pair elapsed time than serial, within 5% of unpinned parallel time, no more than 12% additional CPU against serial, and summed per-process peak RSS within 15% of the serial sum and below 1 GiB. Require identical encoded bytes across arms and exact dimensions and RGBA digests with both native and independent FFmpeg decoders. Repeat with the installed encoder after the Clan switch.
