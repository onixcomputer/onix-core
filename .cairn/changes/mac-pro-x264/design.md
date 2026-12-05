## Operator use

```bash
/etc/mac-pro-x264 ./source.mkv ./render.mkv
```

Encodes the first video stream to H.264 with `veryfast`, CRF 23 and 8-bit 4:2:0 in Matroska, pinned to CPUs 4–11. Audio, subtitles and other streams are dropped; the output path must be new, and the input must be a readable regular file. Use stock `ffmpeg` for other codecs, settings, container features or two-pass work.

Because the thread count follows the CPU affinity, the banked bitstream is not byte-identical to stock's, and frame threading makes repeated runs vary slightly. The final proof measures each encode against the original source, requires the launcher's minimum plane PSNR to stay within 0.5 dB of stock, a size within 5%, and run-to-run size stability within 0.5%. The measured gain applies to warm local sources, not network or cold-disk reads.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and four, eight, twelve and sixteen explicit encoder threads on that bank. Use 120-frame 1080p60 and 24-frame 4K30 fixtures with seeded noise. Rotate three repetitions and require pinning to cut median elapsed by at least 10%, median CPU by at least 50% and peak RSS by at least 15%, with no arm slower than stock's worst. Select the plain pinned shape because explicit twelve and sixteen threads did not improve on it. Repeat with the exact staged and installed launcher, verify source-referenced quality, output size and run-to-run size stability, and preserve the previous EFI slot through the gated Clan switch.
