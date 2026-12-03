## Operator use

As a privileged media operator, use the [existing decoder and scaling recipe](../mac-pro-preview-tool/design.md#operator-use) for SDR or the [PQ-to-BT.709 filter](../mac-pro-hdr-preview/design.md) for HDR10. For a 16:9 HDR10 input readable by the transient media user:

```bash
(set -o noclobber; mac-pro-avd-run --av1-preview -i /path/to/hdr-input.mkv \
  -vf "$(cat /etc/ffmpeg-asahi/pq-to-bt709.filter)" > preview.mkv)
```

The filter must return SDR frames in system memory. The mode encodes the first video stream only, using `libsvtav1` preset 6, CRF 37 and parallelism level 4; `lp` is not a thread limit. It writes 8-bit 4:2:0 AV1 in streamable Matroska to stdout. Apple AVD handles input decoding; Honeykrisp runs the GPU filter; AV1 encoding is on the CPU. Use H.264 for clients that do not support AV1 in Matroska.

For two concurrent previews, opt into [disjoint performance-core banks](../mac-pro-av1-cpu-banks/design.md) with `--cpu-bank` before `--av1-preview`.

## Qualification

Use identical input and GPU filtering for libaom at speed 6 (row MT, 12 threads, two tiles, CRF 32) and the selected SVT mode. Give libaom a seekable Matroska target; the SVT mode must work with unseekable stdout. Independently decode both outputs, check codec, frame count and SDR format, and score SSIM against the common post-filter frames. On each fixture, require at least 30% lower median end-to-end time, at most 10% larger output, and an absolute SSIM loss of at most 0.005. Verify the exact staged and installed launchers, H.264 and raw invocation, unchanged policy and device access, and the previous EFI payload.
