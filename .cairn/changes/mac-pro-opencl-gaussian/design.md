## Operator use

With existing access to the Apple render node and an 8-bit `yuv420p` source:

```bash
mac-pro-opencl-run ffmpeg-asahi -nostdin -n \
  -init_hw_device opencl=ocl:0.0 -filter_hw_device ocl -i input.mp4 \
  -vf "$(cat /etc/ffmpeg-asahi/opencl-gaussian.filter)" \
  -c:v libx264 -c:a copy output.mp4
```

The launcher selects the signed Rusticl output of the locked Mesa release, enables its `asahi` backend, and clears inherited explicit ICD filenames in the child. It leaves the Mac Pro's patched Vulkan build and render permissions alone. The preset uploads 8-bit planar frames, convolves all three planes with the outer product of `[1, 6, 15, 20, 15, 6, 1]` normalized by 4096, and downloads `yuv420p`. It is for CPU headroom, not the lowest offline wall time, and is not a bit-exact CPU replacement. Initial shader compilation can take longer. Throughput qualification includes upload and download, but excludes the output encoder shown above.

## Qualification

Use 96-frame deterministic texture at 720p and motion at 1080p. Rotate four matched CPU and GPU filter runs, including the first use of an empty private shader cache. Require the physical Apple M2 Ultra renderer, all frames with the same geometry and format, at least 50 dB full-frame PSNR against the same CPU coefficients, at least 50% lower median process CPU time, at least 30 fps median and no run below 27 fps. Check matching kernel/IOMMU fault messages and remove test fixtures. Repeat with the exact launcher and preset and after the Clan switch.
