## Isolation

Append the hash-pinned upstream Mesa commit `c7904864d41c66254cb25a0612c5b6ba4537619b` only to `hardware.graphics.package` on the Mac Pro. No Asahi input or fleet pin moves. Qualify the candidate ICD per process before exposing it through the generation's graphics-driver link.

## Operator use

With existing `video` and `render` access, set `VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json` to select Honeykrisp rather than a software ICD. On an authorized, readable VP9 Profile 0 input, the following null sink keeps decoded frames on the hardware path:

```sh
ffmpeg -nostdin -xerror \
  -init_hw_device drm=prime:/dev/dri/renderD128 -filter_hw_device prime \
  -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi \
  -i /absolute/path/to/readable-input.webm -map 0:v:0 -an \
  -vf 'hwmap=mode=read+direct,format=drm_prime,hwmap=derive_device=vulkan:mode=read+direct,format=vulkan' \
  -c:v wrapped_avframe -f null -
```

Run one job per existing [decoder slice](../mac-pro-parallel-avd/design.md). The DRM PRIME hop is explicit: FFmpeg 9.0.2's single `hwmap` from VA-API to Vulkan can fail before entering the Vulkan importer. For a byte check, append `hwdownload,format=nv12` and hash raw frames instead of using the null sink. That final download is not part of the decoder-to-GPU handoff.

## Qualification

Run the same bounded VP9 fixture with the deployed and patched ICDs. Require explicit VA-API output, the expected physical decoder for each slice, Apple M2 Ultra rather than a software GPU, and successful direct maps. Compare the complete NV12 frame hashes against software decode and the existing VA-API download path. Check a separate GPU compute smoke and watch for AVD, GPU and IOMMU faults. Benchmark any preview filter against a matched CPU scale separately; the driver fix does not imply that every graph is faster.

Prebuild the exact same Mesa derivation in the complete system profile. Compare the kernel, initrd, OpenSSH inputs, device slices, and installed FFmpeg and VA-API driver. Deploy through Clan from main, then rerun frame parity with the installed ICD and verify pinned management and the previous boot payload.
