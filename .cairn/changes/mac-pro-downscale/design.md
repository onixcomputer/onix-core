## Operator use

Use on progressive, square-pixel 4K SDR input that is already 8-bit 4:2:0 BT.709. This is a fixed 3840×2160 → 1920×1080 spline downscale, not a general scaler.

```bash
mapfile -t opts < /etc/mac-pro-downscale.opts
taskset -c 4-11 ffmpeg -nostdin "${opts[@]:0:2}" -i input.mkv \
  "${opts[@]:2}" -fps_mode passthrough -c:v libx264 -preset veryfast -c:a copy -n proxy.mkv
```

The first two entries set the simple filter pool; the last two select the output video filter. Affinity covers the whole FFmpeg process, including decoder and encoder. Choose the codec and container separately. Results are bit-exact to stock `scale` output for the qualified path; zscale was measured in the same harness and showed no thread-count win, so it is out of scope.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and one, two, four and eight filter threads on that bank. Use 120-frame 4K50 motion and detailed layouts with BT.709 limited-range 4:2:0 input and `framemd5` output. Require identical frame hashes across arms, at least 20% lower median elapsed and no more than 20% extra CPU than stock, worst elapsed at least 10% below stock, and peak RSS at most 512 MiB. Choose the smallest passing thread count. Repeat with the exact staged and installed option file, and preserve the previous EFI slot through the gated Clan switch.
