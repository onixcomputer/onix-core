## Operator use

```bash
(set -o noclobber; mac-pro-jpeg-xl pack 0 photo-a.jpg > photo-a.jxl) &
a=$!
(set -o noclobber; mac-pro-jpeg-xl pack 1 photo-b.jpg > photo-b.jxl) &
b=$!
status=0
wait "$a" || status=1
wait "$b" || status=1
if (( status == 0 )); then
  (set -o noclobber; mac-pro-jpeg-xl restore < photo-a.jxl > restored-a.jpg)
fi
```

Give simultaneous jobs different banks. Bank 0 uses CPUs 4–11 and bank 1 uses 16–23; these are affinity masks, not reservations. `pack` accepts readable regular JPEG files, uses eight workers at effort 4, and emits a JPEG XL stream that retains the original JPEG. `restore` uses two workers and requires true JPEG reconstruction; it will not create a newly encoded JPEG from pixels. Both write only stdout. Check the result before replacing originals, and discard incomplete output on errors. Requalify the CPU masks on a topology change.

## Qualification

Generate deterministic 12 MP and 20 MP JPEGs from the installed FFmpeg in private RAM. Rotate four trials per arm, solo and paired. Compare with single-worker and automatic libjxl pools at the same effort; swap the assigned banks across trials. Require at least 15% less median wall time than one worker for each workload; for the paired workload, stay within 10% of auto wall time, spend at least 15% less process CPU time, and stay within 10% of auto summed peak RSS and below 1,200 MiB. Output must not exceed the input or grow more than 0.5% versus auto and must restore byte-for-byte. Repeat with the exact launcher, including usage, non-JPEG input, and truncated-archive rejection, before and after the Clan switch.
