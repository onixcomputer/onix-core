## Operator use

For known interlaced material with correct top/bottom-field metadata. This was qualified on constant-rate 1080i, 8-bit YUV 4:2:0 BT.709. It emits one progressive frame per field without changing frame size or color tags. Do not use it for progressive, telecined, or mixed material.

```bash
mapfile -t bwdif < /etc/mac-pro-bwdif.opts
taskset -c 4-11 ffmpeg -nostdin "${bwdif[@]:0:2}" -i input.mkv \
  -map 0:v:0 -map '0:a?' "${bwdif[@]:2}" -fps_mode passthrough \
  -c:v ffv1 -c:a copy -n deinterlaced.mkv
```

The first two entries set the simple filter pool; the last two select the output video filter. Affinity covers the entire FFmpeg process, including any decoder and encoder. Choose the codec separately. The measured gain is for filtration with raw input and output in RAM, not a promise about end-to-end transcodes.

## Qualification

Rotate stock auto threads, two/four/eight unpinned, two/four/eight on CPUs 4–11, and four on CPUs 4–7. Compare 1080i top-field-first motion at 60000/1001 fields/s and bottom-field-first graphics at 50 fields/s. Require exact raw output, at most 192 MiB peak process RSS and worst throughput no lower than 85% of stock. Require either 15% lower median elapsed with at most 5% more CPU, or 25% lower median CPU with at most 5% more elapsed. Choose the passing bank preset with the lowest medians on both fixtures.

Compare the documented invocation with stock using the exact staged and installed options. Verify all progressive frames, doubled cadence, PTS, geometry, chroma location and BT.709 limited-range tags. Use the gated Clan switch and verify the previous EFI slot.
