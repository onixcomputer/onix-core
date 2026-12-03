## Operator use

Run as an existing authorized media user with read access to the input and write access to the output directory. For a 3840×2160, 16:9, SDR BT.709 VP9 Profile 0 source:

```sh
VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
  ffmpeg-asahi -nostdin -xerror -n \
  -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi \
  -i input.webm -map 0:v:0 -an \
  -vf 'libplacebo=w=1920:h=1080:format=nv12:colorspace=bt709:range=tv:color_primaries=bt709:color_trc=bt709:dithering=none:downscaler=bilinear:upscaler=bilinear:disable_linear=1:skip_aa=1:peak_detect=0,format=nv12' \
  -c:v libx264 -preset veryfast -crf 23 -movflags +faststart preview.mp4
```

Libplacebo accepts the VA-API frames directly. Do not put `hwdownload` in front of the filter. The trailing `format=nv12` requests CPU-readable scaled frames for libx264. `-n` leaves existing output files untouched. For concurrent jobs use the existing [per-engine slices](../mac-pro-parallel-avd/design.md); run the command with the appropriate authorized identity and a writable output path. This recipe does not handle HDR, audio, or non-16:9 sources.

## Package and qualification

Project just the `ffmpeg` executable of the pinned variant to `bin/ffmpeg-asahi`, leaving stock FFmpeg and `ffprobe` on their original paths. No wrapper, new input pin, full FFmpeg build, environment-wide graphics defaults, or device grants are needed.

Compare complete 1080p frame hashes to the same GPU filter fed by a deliberate VA-API download and CPU upload. Require the expected hardware engine, Honeykrisp, and identical output from the two GPU input paths. Independently decode the MP4 with stock FFmpeg. Benchmark the two scaling paths without encoding using the same fixture and an ABBA order; CPU scaling does not claim the same pixel values as the different GPU filter. Keep the stock system binaries, drivers and prior boot payload during the Clan switch.
