## Operator use

```bash
mapfile -t opts < /etc/mac-pro-gblur.opts
taskset -c 4-11 ffmpeg -nostdin "${opts[@]:0:2}" -i input.mkv \
  "${opts[@]:2}" -fps_mode passthrough -c:v libx264 -preset veryfast -c:a copy -n blurred.mkv
```

The preset applies a Gaussian blur with sigma 1.5 and four filter threads on CPUs 4–11. Frames are bit-exact to stock gblur with that sigma. Affinity covers the whole FFmpeg process. Choose codec and container separately; sizes are fixed, so it is not a variable-radius UI.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and two, four and eight filter threads on that bank. Use 60-frame 1080p60 and 24-frame 4K30 layouts with seeded noise and `framemd5` output. Require identical frame hashes, at least 55% lower median elapsed, no more than 5% extra CPU, a worst run at least 50% below stock, and peak RSS at most 1.10× stock. Choose the smallest passing thread count. Repeat with the exact staged and installed option file and preserve the previous EFI slot through the gated Clan switch.
