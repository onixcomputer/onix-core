## Operator use

Run on `britton-mac-pro` as an operator with access to the existing DRM render node:

```bash
VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
  ffmpeg-asahi -init_hw_device vulkan=vk:0 -filter_hw_device vk \
  -i banded-sdr.mkv -vf "$(cat /etc/ffmpeg-asahi/sdr-deband.filter)" \
  -c:v libx264 -preset veryfast -crf 20 -c:a copy -n clean-sdr.mkv
```

Use on 8-bit limited-range BT.709 SDR video with visible banding. The preset preserves geometry and cadence and outputs 8-bit limited-range BT.709. It does not add grain or dithering. Do not use it to interpret HDR or untagged sources. Use software debanding when minimum elapsed time on an idle host matters more than CPU headroom.

## Qualification

Compare four rotated 96-frame 3840×2160 pairs at 30 fps against the CPU `deband` filter with eight filter threads. Both paths emit software YUV to include GPU download and do not include compressed decode or encode. Require at least 50% lower median process CPU and at least 45 fps in every GPU run. On eight distinct frames with quantized gradients and a moving hard edge, measure luma PSNR against the original clean frames. Require at least 1 dB improvement over the banded input and no more than 0.3 dB loss against software debanding. Verify the physical GPU, BT.709 limited-range metadata, output geometry, cadence and complete frame counts before and after activation.
