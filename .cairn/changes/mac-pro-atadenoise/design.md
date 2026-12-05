## Operator use

Use on noisy progressive 8-bit 4:2:0 BT.709 SDR video when a temporal average denoise is wanted:

```bash
mapfile -t opts < /etc/mac-pro-atadenoise.opts
taskset -c 4-11 ffmpeg -nostdin "${opts[@]:0:2}" -i input.mkv \
  "${opts[@]:2}" -fps_mode passthrough -c:v libx264 -preset veryfast -c:a copy -n denoised.mkv
```

The first two entries set the simple filter pool; the last two select the output video filter with default `atadenoise` thresholds, which require temporal context and are not frame-parallel replacements for a different denoiser. Affinity covers the whole FFmpeg process. Output frames are bit-exact to stock `atadenoise` for the qualified path; the gain is in scheduling, not a different algorithm. Choose the codec separately.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and two, four and eight filter threads on that bank. Use 60-frame 1080p60 and 24-frame 4K30 layouts with seeded temporal noise and `framemd5` output. Require identical frame hashes across arms, at least 50% lower median elapsed, no more than 5% extra CPU and a worst run at least 45% below stock, with peak RSS at most 512 MiB. Choose the smallest passing thread count. Repeat with the exact staged and installed option file, and preserve the previous EFI slot through the gated Clan switch.
