## Operator use

For a trusted local single-video AV1 file, pass the options before the input. This Bash example writes a keyframe index of timestamps and decoded SHA-256 digests, with the input time base and no output overwrite:

```bash
mapfile -t opts < /etc/ffmpeg-asahi/av1-keyframes.opts &&
  taskset -c 4-11 ffmpeg-asahi -nostdin -xerror -copyts "${opts[@]}" \
    -i input.mkv -map 0:v:0 -an -sn -dn -fps_mode passthrough \
    -c:v rawvideo -threads 1 -enc_time_base demux -f framehash -n keyframes.sha256
```

Use the output only on success. This is native CPU decode on one Avalanche bank, not Apple video-decoder offload. Non-key pictures are intentionally omitted; do not use these options for playback, arbitrary frame grabs, or transcoding a complete clip. The mask constrains this invocation; it does not reserve the cores.

## Qualification

Generate 96-frame 3840×2160 AV1 fixtures with a 24-frame key interval: 30 fps BT.709 SDR with one tile and 60 fps BT.2020/PQ-tagged 10-bit texture requesting a 2×2 tile grid and grain. On CPUs 4–11, compare four rotated native runs using full decode followed by I-picture selection versus decoder-side keyframe selection. Confirm the reference contains only flagged keyframes for these fixtures. Time the complete command with a null sink, not encoding or disk I/O. Require at least 50% less median wall time, 60% less median process CPU time and no increase in process peak RSS. Compare all four keyframes per input: dimensions, pixel format, sample aspect, presentation timestamps, durations, color tags and complete decoded SHA-256 digests. Repeat from the built option file and after Clan activation.
