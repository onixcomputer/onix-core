## Operator use

Use on progressive, square-pixel 16:9 BT.709 limited-range SDR material that is already 8-bit 4:2:0. Use this when CPU headroom matters more than the shortest elapsed time. Use the software path when it doesn't.

```sh
VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
  ffmpeg-asahi -nostdin -filter_threads 1 -init_hw_device vulkan=vk:0 -filter_hw_device vk \
  -i input.mkv -map 0:v:0 -map '0:a?' \
  -vf "$(cat /etc/ffmpeg-asahi/upscale-2160p.filter)" \
  -fps_mode passthrough -c:v libx264 -preset veryfast -c:a copy -n upscale.mkv
```

The preset uses Spline36 in the source transfer function and emits 3840×2160 software frames. It is not a bit-exact substitute for zimg. It does not convert HDR, deinterlace, interpret untagged color, or fix an aspect ratio.

## Qualification

Compare four alternating pairs on 60-frame 1080p30 motion and 720p60 graphics. The software reference is `zscale` Spline36 with eight filter threads; the Vulkan path uses one filter thread. Both paths emit software YUV into RAM, including GPU transfers and excluding compressed decode and encode. Require at least 35% less median process CPU, all GPU runs at or above input cadence, below 256 MiB process peak RSS, and at least 45 dB minimum per-frame luma and chroma PSNR against the software reference. Check that the physical GPU was selected, that frame count, cadence, geometry and BT.709 limited-range tags are preserved, and that runs reproduce both output digests. Repeat with the exact preset and after the switch, and check for GPU faults.
