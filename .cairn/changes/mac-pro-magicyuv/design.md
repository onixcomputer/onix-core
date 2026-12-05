## Operator use

Use for a temporary lossless editing intermediate from progressive, tagged 8-bit BT.709 `yuv420p` or `yuv422p`. Verify that the editor can open MagicYUV in Matroska. Use FFV1 for archival copies.

```bash
mapfile -t opts < /etc/mac-pro-magicyuv.opts
taskset -c 4-11 ffmpeg -nostdin -i input.mkv -map 0:v:0 -an \
  "${opts[@]}" -n intermediate.mkv
```

The preset uses four threads and gradient prediction. It refuses automatic pixel-format conversion and passes through frame timestamps, subject to the container's time base. The example creates a video-only intermediate; it does not copy unrelated tracks. Affinity applies to the whole FFmpeg process. The size premium depends on the content. The measurements use RAM-backed video and include encoding and muxing or demuxing and decoding, not a cold-disk editing session.

## Qualification

Rotate unpinned FFV1 v3 with intra-only frames and slice CRCs, four-thread FFV1 on CPUs 4–11, and four-thread MagicYUV, Ut Video (left and median), FFVHuff and all-intra lossless x264 on the same bank. Use a deterministic 36-frame, 1080p59.94 `yuv420p` motion fixture and a 24-frame, 4K30 `yuv422p` texture fixture with temporally varied seeded noise. Compare all decoded planes against the original, check every packet's keyframe flag and cadence at Matroska precision, and seek to two interior frames. Require BT.709 limited-range tags and source geometry and pixel format.

Require both fixtures to encode at least 15% faster than stock FFV1 and 30% faster than four-thread FFV1, with no worse slowest encode and at least 15% lower median encoding CPU than four-thread FFV1. Decode must stay within 15% of four-thread FFV1 time and CPU. Cap peak RSS at 256 MiB for 1080p and 512 MiB for 4K and file size at 1.65× the smaller FFV1 control. Repeat using the exact built and installed options.
