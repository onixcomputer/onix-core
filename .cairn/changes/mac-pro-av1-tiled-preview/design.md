## Operator use

For an already resized and tagged 1080p BT.709 SDR source, use the existing FFmpeg and pass the preset explicitly:

```bash
ffmpeg -i source-1080p-sdr.mkv -map 0:v:0 -an \
  -c:v libsvtav1 -preset 6 -crf 37 -pix_fmt yuv420p \
  -svtav1-params "$(cat /etc/ffmpeg-asahi/av1-tiled-preview.params)" \
  -n preview.mkv
```

The file is the value for `-svtav1-params`, not an FFmpeg `-fpre` file. SVT-AV1 expresses tile columns and rows as powers of two. `tile-columns=1:tile-rows=1` requests a 2×2 grid and `lp=4` preserves the existing preview encoder's parallelism. This changes the bitstream, not the Mac's decoder, existing files, or defaults. The measurement covers native software decode, not display, network, or hardware-decoder performance.

## Qualification

Compare four rotated pairs per input at preset 6, CRF 37, and LP 4. Encode a 60-frame 1080p30 motion clip and a 60-frame 1080p60 texture clip. Confirm a 2×2 tile grid and all 60 frames with the original cadence, geometry, and limited-range BT.709 tags. Time 180 decoded frames per run with the same eight dav1d workers on the first Avalanche bank and no re-encoding. Require at least 15% lower median decode wall time and 8% lower CPU time on both fixtures. Growth must not exceed 2% and SSIM versus the original must not fall by more than 0.001. Repeat on the installed preset after Clan activation.
