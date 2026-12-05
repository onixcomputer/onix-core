## Operator use

For mild temporal denoise before compression:

```bash
mapfile -t opts < /etc/mac-pro-hqdn3d.opts
taskset -c 4-11 ffmpeg -nostdin "${opts[@]:0:2}" -i input.mkv \
  "${opts[@]:2}" -fps_mode passthrough -c:v libx264 -preset veryfast -c:a copy -n denoised.mkv
```

The preset uses luma 4:3 and chroma 6:4.5 with two filter threads on CPUs 4–11. Frames are bit-exact to stock hqdn3d with those strengths. It needs temporal context; do not use it on single frames. Peak memory is about 5% above stock on 4K input, which is why the qualification bound is relative to stock rather than the 256 MiB absolute cap used in the first screen.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and two, four and eight filter threads on that bank. Use 60-frame 1080p60 and 24-frame 4K30 layouts with seeded temporal noise and `framemd5` output. Require identical frame hashes, at least 25% lower median elapsed, no more than 5% extra CPU, a worst run at least 15% below stock, and peak RSS at most 1.15× stock. Choose the smallest passing thread count. Repeat with the exact staged and installed option file and preserve the previous EFI slot through the gated Clan switch.
