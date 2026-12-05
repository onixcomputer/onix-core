## Operator use

```bash
/etc/mac-pro-x265 ./source.mkv ./render-hevc.mkv
```

The launcher reads the first video stream's height and chooses the qualified HEVC threading: sources under 2160 lines use `pools=8:frame-threads=4`; 2160-line and taller sources use eight frame threads. Both branches pin to CPUs 4–11, encode Main 8-bit `fast` CRF 24 4:2:0 Matroska, drop audio and subtitles, require a new output path, and refuse unreadable input or unreadable height metadata. Use the paired slice preset or stock FFmpeg for Main 10 or other settings.

Branch selection is by height only; a 1080p source is encoded with the small-frame branch regardless of its aspect ratio. Frame-threaded output is not byte-identical to stock and repeated runs can vary. The qualification measures each branch against the previous launcher and requires size within 0.2% and minimum plane PSNR within 0.5 dB.

## Qualification

Use 120-frame 1080p60, 24-frame 4K30 and 24-frame 720p30 fixtures with seeded noise. Compare the previous launcher against the new one, four rotations each. Require the 1080p branch to cut median elapsed by at least 20% and median CPU by at least 35% versus the previous launcher, the 4K branch to stay within 10% elapsed and 10% CPU because the height probe costs a few tens of milliseconds, and the 720p smoke case to stay within 0.5 dB PSNR and 0.2% size. All cases must keep output size within 0.2% and PSNR within 0.5 dB of the previous launcher. Repeat with the exact staged and installed launcher and preserve the previous EFI slot through the gated Clan switch.
