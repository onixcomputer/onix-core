## Operator path

Use the existing Apple AVD driver and standard FFmpeg on the Mac Pro. A headless job must already have access to the DRM render node and the video and media-control nodes; the latter two use the existing `video` group. The qualification uses an unprivileged transient unit with only those devices, no network, and an automatically removed runtime directory. No access is added to the reviewer or other users.

```sh
vainfo --display drm --device /dev/dri/renderD128
ffmpeg -nostdin -xerror -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 \
  -hwaccel_output_format vaapi -i input.webm -map 0:v:0 -an -f null -
```

For CPU-readable 8-bit frames, use `-vf hwdownload,format=nv12`. Hardware output is opt-in. The published measurements cover VP9 Profile 0, not other codecs, formats or encoding.

## Admission and switch

Generate disposable 1080p and 4K VP9 fixtures. Compare SHA-256 hashes of every downloaded NV12 frame with software output. Compare two runs per arm in ABBA order for decode-only and download paths. Require explicit `vaapi` output, at least 30 fps and 30% lower process CPU time per frame at 4K for decode-only. Prebuild the exact profile, compare kernel, initrd, SSH policy and the existing driver path, and deploy from main via `onix-deploy --backend clan`. Repeat 4K parity and the CPU/throughput checks with the live tool paths, and verify management and the prior boot payload.
