## Placement and access

A privileged operator runs `mac-pro-avd-run` with FFmpeg arguments. It tries two nonblocking locks in `/run/lock`, one per engine. It holds the lock while its transient service runs. A service with the fixed slot name also counts as busy if its client has exited. A third caller gets exit 75. If FFmpeg fails, return its status instead of trying the other engine. This coordinates launcher invocations, not manual jobs; use the manual slices separately.

Jobs run as dynamic non-root users, with `video` and `render` supplementary groups only inside the unit. The existing slice still selects the physical video/media pair and the renderer. The service has a private network, read-only system filesystem and no home access. It uses the existing pinned `ffmpeg-asahi` executable with the VA-API and Honeykrisp options already set. Arguments pass through without systemd environment expansion.

## Operator use

Run the same command in two privileged shells with distinct inputs and outputs. Inputs must be absolute paths readable by the service outside private directories such as `/home` and `/tmp`. Stream the output through stdout; the calling shell owns the output file. This example uses the [PQ-to-BT.709 preset](../mac-pro-hdr-preview/design.md) with a supported 4K VP9 Profile 2 source:

```bash
(set -o noclobber; mac-pro-avd-run -i /var/lib/media/input-pq.webm -map 0:v:0 -an \
  -/filter:v /etc/ffmpeg-asahi/pq-to-bt709.filter \
  -c:v libx264 -preset veryfast -crf 23 \
  -movflags +frag_keyframe+empty_moov+default_base_moof -f mp4 pipe:1 > preview.mp4)
```

For SDR, use the filter from the [SDR recipe](../mac-pro-preview-tool/design.md). Replace `+faststart` with the fragmented MP4 options above for a nonseekable output. GPU scaling and tone mapping are unchanged; libx264 still runs on the CPU. Use the manual workflow when the service needs to write a seekable output directly.

## Qualification

Exercise both physical engines, reject a third call, and verify non-root rejection, failed-job status, and slot reuse. Compare two concurrent complete previews with the same executable and sandbox, with versus without automatic isolation. Require equivalent decoded output and at least 35% higher median aggregate throughput. Prebuild the exact Mac-only closure. Verify firmware, boot inputs, media binaries, existing slices, management and the prior EFI payload are unchanged through the Clan switch.
