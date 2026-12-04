## Operator use

For a trusted single-video 8-bit monochrome mask or matte (decoded format `gray`):

```bash
taskset -c 4-11 ffmpeg-asahi -nostdin -n -filter_complex_threads 4 \
  -i input.mkv -/filter_complex /etc/ffmpeg-asahi/gray-mask-open.filter \
  -map '[clean]' -an -fps_mode passthrough -c:v ffv1 -pix_fmt gray output.mkv
```

This applies erosion then dilation with a full 3×3 square. It removes small bright features and can change larger boundaries. It is not color processing, alpha premultiplication, or a privacy redaction tool. The graph consumes the first video stream from input zero. Use a fresh output path; the recipe writes a lossless grayscale video only. No render-node access is needed.

## Qualification

On Avalanche CPUs 4–11, compare eight slice workers with the usual separate erosion and dilation against two, four and eight workers with the native opening. Use 120 binary 1920×1080 frames and 72 soft-mask 3840×2160 frames with moving shapes, isolated noise and edge pixels, reading and writing raw gray frames in private RAM. Count all output frames and compare every byte. Time the filter and RAM I/O, not a compressed decoder or encoder.

Require at least 60% lower median elapsed and 70% lower median process CPU, worst elapsed at most 55% of the control median, every run at least 60 fps (1080p) or 30 fps (4K), and export peak RSS at most 320 MiB and 1.7× the control. Verify loading the exact graph from a file. Independently compute edge samples for a small odd-sized clip and compare irregular, nonzero presentation timestamps with the two-filter reference. Repeat with the exact built and installed assets.
