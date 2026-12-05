## Operator use

```bash
/etc/mac-pro-av1 ./source.mkv ./render-av1.mkv
```

Encodes the first video stream with SVT-AV1 preset 6, CRF 30, 8-bit 4:2:0 in Matroska, pinned to CPUs 4–11. Audio, subtitles and other streams are dropped; the output path must be new and the input must be a readable regular file. Use the preview preset for fast low-quality review copies, or stock FFmpeg for other presets, 10-bit, tiles or two-pass work.

The launcher passes no SVT tuning parameters, so the encoder keeps its default parallelism and matched stock output size and source-referenced quality for the qualified fixtures. Frame threading makes the bitstream not byte-reproducible; the proof accepts either byte equality or PSNR within 0.5 dB, plus size within 1% and run-to-run size stability. Warm local sources only.

## Qualification

Compare stock FFmpeg, the same pinned to CPUs 4–11, and explicit SVT logical-processor budgets of four, eight and twelve with a 2×2 tile grid on that bank. Use 120-frame 1080p60 and 24-frame 4K30 fixtures with seeded noise, preset 6 CRF 30 Main. Rotate three repetitions; require the pinned shape to cut median elapsed by at least 60% at 1080p and 35% at 4K, median CPU by at least 40%, worst elapsed by at least 30% and peak RSS by at least 10%, with no more than 1% size change. Select the plain pinned shape because explicit logical-processor budgets changed the bitstream without beating it.

Repeat with the exact staged and installed launcher, require byte-identical output to stock plus size stability, and preserve the previous EFI slot through the gated Clan switch.
