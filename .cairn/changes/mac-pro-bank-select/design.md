## Operator use

```bash
/etc/mac-pro-x264 --bank 1 ./second.mkv ./second-render.mkv &
/etc/mac-pro-x264 ./first.mkv ./first-render.mkv
```

`--bank 0` selects CPUs 4–11 and `--bank 1` selects 16–23; omitting the flag keeps bank 0, so existing two-argument calls are unchanged. The flag works the same way on `mac-pro-x265`, `mac-pro-av1` and `mac-pro-avif`. An unknown bank or a missing input/output exits 64. For a pair of renders, run one on each bank; both keep near-solo speed because the banks are disjoint. Settings, quality and output bytes/PSNR do not depend on the bank beyond normal threading variation.

## Qualification

Use a 30-frame 1080p60 clip for x264, x265 and AV1 and a 1440p PNG for AVIF. For each launcher, run the default invocation and `--bank 1` and require output size within 0.2% and, for video, source-referenced minimum plane PSNR within 0.5 dB; AVIF must be byte-identical. Then measure three rotations of two concurrent x264 renders on bank 0 against one on each bank; require pair completion at least 20% lower across banks with no more than 15% extra summed CPU. Check that `--bank 2`, a bare `--bank`, and missing arguments exit 64. Repeat with the exact staged and installed launchers and preserve the previous EFI slot through the gated Clan switch.
