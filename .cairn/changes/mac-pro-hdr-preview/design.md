## Operator use

Use for correctly tagged 3840×2160, 16:9 VP9 Profile 2 video with `yuv420p10le`, BT.2020 non-constant-luminance matrix and primaries, SMPTE ST 2084 (PQ) transfer, and limited range. Check the source tags with `ffprobe -show_streams`; bit depth alone does not imply HDR. Use the separate [SDR recipe](../mac-pro-preview-tool/design.md) for SDR sources.

```sh
VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
  ffmpeg-asahi -nostdin -xerror -n \
  -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi \
  -i input-pq.webm -map 0:v:0 -an \
  -/filter:v /etc/ffmpeg-asahi/pq-to-bt709.filter \
  -c:v libx264 -preset veryfast -crf 23 -movflags +faststart preview-sdr.mp4
```

Use an existing authorized media identity and the [physical decoder slices](../mac-pro-parallel-avd/design.md) when scheduling jobs. The filter uses Mobius tone mapping with static peak metadata when present, then ordered dithering for 8-bit NV12. The two final filters remove source HDR mastering and content-light metadata that FFmpeg can otherwise pass to the SDR MP4. The preset does not retag the input. The command makes a video-only preview and runs the H.264 encode on the CPU. Do not put `hwdownload` in front of the filter.

### HEVC Main 10 with GPU tone mapping

Use the same preset for correctly tagged 3840×2160, 16:9 HEVC Main 10 HDR10 sources (`yuv420p10le`, limited-range BT.2020 non-constant-luminance, SMPTE ST 2084). Check the tags with `ffprobe -show_streams`. HLG, Dolby Vision, and HDR10+ are not qualified by this recipe.

```sh
VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
  ffmpeg-asahi -nostdin -xerror -n -hwaccel none \
  -i input-hdr10.mp4 -map 0:v:0 -an \
  -/filter:v /etc/ffmpeg-asahi/pq-to-bt709.filter \
  -c:v libx264 -preset veryfast -crf 23 -movflags +faststart preview-sdr.mp4
```

HEVC decoding and H.264 encoding run on the CPU. Libplacebo uploads the decoded frames to the GPU for tone mapping and scaling. The caller needs access to the DRM render node, but not the `video` group, AVD devices, or an AVD slice. FFmpeg listing a hardware encoder does not mean this Mac's active driver supports it.

## Verification

Use a synthetic 10-bit PQ fixture with a range of luma and chroma samples. Compare P010 hashes to software decode and the preset’s 1080p output to the same GPU tone mapper with a deliberate upload. Check the output pixels change when the PQ transfer is removed in a negative control. Verify BT.709 and removal of HDR side data by inspecting the output MP4 and decode every frame with stock FFmpeg. Measure decode plus tone map without encode; the CPU implementation is a performance reference, not a byte-parity reference. Confirm that activating the file does not change the boot inputs, firmware, executables, drivers, or routes.
