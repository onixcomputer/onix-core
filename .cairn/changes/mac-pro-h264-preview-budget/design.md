## Operator use

With `sdr_filter` set to the filter in the [SDR VP9 recipe](../mac-pro-preview-tool/design.md), run as a privileged operator:

```bash
(set -o noclobber; mac-pro-avd-run --h264-preview \
  -i /var/lib/media/input.webm -vf "$sdr_filter" > preview.mp4)
```

Pass input and filter options only. This mode of the [two-engine launcher](../mac-pro-avd-allocation/design.md) appends one video-only fragmented MP4 output to stdout, with libx264 veryfast, CRF 23, and 12 encoder threads. It trades a small amount of throughput for lower process memory. The original passthrough invocation, VA-API decode path, and GPU filters are unchanged. Changing x264's thread count can change the lossy bitstream and its decoded pixels.

## Qualification

Use 180 frames of synthetic 4K60 SDR VP9 decoded by the Apple engines, scaled to 1080p with Honeykrisp and encoded to fragmented H.264/BT.709. Use three rotated trials each for automatic, eight, and twelve threads in one- and two-job runs. Preserve at least 95% of automatic throughput and stay within 5% of CPU time per frame in both runs. Require SSIM of at least 0.995 against the automatic encode, and either 20% lower summed per-process peak RSS, 15% lower CPU cost, or 10% higher throughput for the pair. Choose twelve over eight to retain more throughput margin. RSS values are per-process high-water marks, not synchronized or deduplicated system memory. Repeat with the installed preset; preserve boot, permissions, and management.
