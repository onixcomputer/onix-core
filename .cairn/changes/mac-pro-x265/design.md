## Operator use

```bash
/etc/mac-pro-x265 ./source.mkv ./render-hevc.mkv
```

Encodes the first video stream to HEVC Main 8-bit with `fast`, CRF 24 and 4:2:0 in Matroska, using eight encoder threads pinned to CPUs 4–11. Audio, subtitles and other streams are dropped; the output path must be new and the input must be a readable regular file. Use the paired slice preset or stock FFmpeg for Main 10, other presets, colour overrides or two-pass work.

Frame-threaded output is not byte-identical to stock's and repeated runs can vary slightly. The qualification measures each encode against the source and requires the launcher's minimum plane PSNR within 0.5 dB of stock, a size within 1% and run-to-run size stability within 0.5%. Warm local sources only.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and eight, twelve and sixteen encoder threads on that bank. Use 120-frame 1080p60 and 24-frame 4K30 fixtures with seeded noise, `fast` CRF 24 Main. Rotate three repetitions; require banked eight threads to cut median elapsed by at least 25%, median CPU by at least 10%, with a worst run at least 15% below stock and peak RSS at most 1.25× stock. Select the smallest passing thread count because twelve and sixteen raise RSS without passing more gates.

Repeat with the exact staged and installed launcher, verify source-referenced quality and size stability, and preserve the previous EFI slot through the gated Clan switch.
