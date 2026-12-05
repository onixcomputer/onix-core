## Operator use

```bash
/etc/mac-pro-x265 --main10 --bank 1 ./hdr-source.mkv ./hdr-render.mkv
```

Flags may be given in either order before two operands; `--` ends flag parsing for leading-dash names. `--main10` selects 10-bit 4:2:0 (`yuv420p10le`) instead of 8-bit, with the same `fast` CRF 24 Matroska contract, height switch and bank pin. Sources below 2160 lines use `pools=8:frame-threads=4`; taller sources use eight frame threads. Output is video-only; the destination must be new. Frame-threaded output is not byte-reproducible; the qualification compares size and source-referenced PSNR.

## Qualification

Use a 96-frame 1080p60 10-bit fixture and a 24-frame 4K30 10-bit fixture. Compare stock FFmpeg with `--main10` on bank 0 and bank 1 over four rotations. Require output size within 0.2%, source-referenced minimum plane PSNR within 0.5 dB, at least 25% lower median elapsed at 1080p and 15% at 4K, median CPU at most 60% of stock at 1080p and 90% at 4K, and peak RSS within 1.25× stock. Also rerun the 8-bit path and require its output and timing to match the installed launcher. Check flag-order and `--` handling and that unknown flags or banks exit 64. Repeat with the exact staged and installed launcher and preserve the previous EFI slot through the gated Clan switch.
