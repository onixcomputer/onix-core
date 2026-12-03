## Operator use

Use on tagged, progressive 8-bit BT.709 limited-range 4:2:0 with left chroma siting. Place a trusted SDR Rec.709 RGB-to-RGB LUT at `grade.cube` in the working directory. The LUT runs in the RGB domain after YUV decoding, with Spline36 chroma reconstruction and left-sited YUV output. Do not use raw YUV, camera log or HDR LUTs with this preset.

```sh
preset=$(cat /etc/ffmpeg-asahi/vulkan-grade.filter) &&
  VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
  ffmpeg-asahi -nostdin -filter_threads 1 -thread_queue_size 1 \
  -init_hw_device vulkan=vk:0 -filter_hw_device vk -i input.mkv \
  -map 0:v:0 -map '0:a?' -vf "$preset:lut=grade.cube" \
  -fps_mode passthrough -c:v libx264 -preset veryfast -c:a copy \
  -thread_queue_size 1 -n graded.mkv
```

Use the existing render access. The preset does not change layout, frame cadence, color tags, or handling of other media. It is not a bit-exact substitute for the CPU implementation.

## Qualification

Compare four rotated 36-frame runs on 1080p60 motion and 4K30 graphics with different deterministic LUTs. Compare against both trilinear and tetrahedral software `lut3d`, with matched BT.709 math, left chroma siting and Spline36 chroma conversion. Measure all frames, including GPU uploads and downloads to software YUV, excluding compressed decode and encode. Require at least 35% less median CPU time than the cheaper software path, no GPU run below input cadence, at most 384 MiB process RSS, and at least 45 dB minimum per-plane per-frame PSNR against the trilinear reference. Check physical GPU selection, frame counts, cadence, format, dimensions, tags, repeatable digests and new kernel faults. Repeat with the literal preset and after the Clan switch.
