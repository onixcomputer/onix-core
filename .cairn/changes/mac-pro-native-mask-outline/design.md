## Operator use

For a trusted single-video 8-bit monochrome mask or matte (decoded format `gray`):

```bash
taskset -c 4-11 ffmpeg-asahi -nostdin -n -filter_complex_threads 4 \
  -i input.mkv -/filter_complex /etc/ffmpeg-asahi/gray-mask-outline.filter \
  -map '[clean]' -an -fps_mode passthrough -c:v ffv1 -pix_fmt gray output.mkv
```

Each output sample is the maximum minus the minimum of its 3×3 neighborhood. A flat area becomes zero; bright values mark local contrast. Use a fresh output path. This is an outline, not the separate mask-opening operation that removes bright specks. The graph consumes the first video stream of input zero, needs no render-node access, and the example writes lossless grayscale video only.

## Qualification

On Avalanche CPUs 4–11, compare an eight-worker split/dilation/erosion/subtract graph against the native gradient at two, four and eight workers. Use 120 binary 1920×1080 frames and 72 soft 3840×2160 matte frames with moving boundaries, noise and edge pixels. Count frames and compare every grayscale sample. Timings include RAM input and output, not compressed decoding or encoding.

Require at least 60% lower median elapsed and 70% lower median CPU, worst elapsed at most 55% of the control median, every run at least 60 fps (1080p) or 30 fps (4K), and peak RSS at most 320 MiB and 1.7× the control. Independently compute the radius-one max-minus-min result on odd-sized frames, including corners, and check irregular, nonzero presentation timestamps. Repeat with the built and installed filter file.
