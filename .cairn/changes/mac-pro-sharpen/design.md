## Operator use

```bash
mapfile -t opts < /etc/mac-pro-sharpen.opts
taskset -c 4-11 ffmpeg -nostdin "${opts[@]:0:2}" -i input.mkv \
  "${opts[@]:2}" -fps_mode passthrough -c:v libx264 -preset veryfast -c:a copy -n sharpened.mkv
```

The preset uses a 5×5 luma kernel at 0.8 and a 3×3 chroma kernel at 0.4, four filter threads, and affinity to CPUs 4–11. Affinity covers the whole FFmpeg process. Output frames are bit-exact to stock `unsharp` with those parameters. Choose codec and container separately; it is not a generic sharpening UI.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and four and eight filter threads on that bank. Use 60-frame 1080p60 and 24-frame 4K30 layouts with seeded noise and `framemd5` output. Require identical frame hashes, at least 25% lower median elapsed, at most 10% extra CPU, worst elapsed at least 20% below stock, and peak RSS at most 512 MiB. Choose the smallest passing thread count. Repeat with the exact staged and installed option file and preserve the previous EFI slot through the gated Clan switch.
