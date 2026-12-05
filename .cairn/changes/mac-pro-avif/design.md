## Operator use

```bash
/etc/mac-pro-avif ./input.png ./output.avif
```

Encodes an 8-bit sRGB RGBA PNG with the same aom settings as `mac-pro-avif-lossless.opts` — lossless 4:4:4, full range, CICP 1/13/0, speed 8, a 2×2 tile grid and row multithreading — but with eight jobs pinned to CPUs 4–11. The output must be a new path. Output bytes are identical to the installed preset for the qualified images; peak RSS is about 4–9% higher. It does not claim metadata parity or apply to animated, higher-depth or HDR AVIF.

## Qualification

Compare the installed preset (four jobs, unpinned), four jobs pinned, eight jobs pinned and eight jobs over both banks. Use deterministic 3840×2160 detail and 2560×1440 gradient RGBA PNGs with nonzero RGB behind alpha zero. Rotate three repetitions; require identical output hashes, at least 20% lower median elapsed, no more than 5% extra CPU, a worst run at least 15% below stock, and peak RSS at most 1.15× stock. Select the smallest passing shape. Repeat with the exact staged and installed launcher and preserve the previous EFI slot through the gated Clan switch.
