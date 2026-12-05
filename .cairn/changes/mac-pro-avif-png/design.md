## Operator use

Use for still images, qualified on 8-bit full-range sRGB RGBA AVIF from the existing lossless 4:4:4 preset. Use a new destination: the native decoder can overwrite an existing PNG.

```bash
mapfile -t opts < /etc/mac-pro-avif-png.opts
out=$(mktemp -d) &&
  taskset -c 4-11 /etc/mac-pro-avifdec "${opts[@]}" -- ./input.avif "$out/restored.png" &&
  printf '%s\n' "$out/restored.png"
```

Four decode jobs and PNG compression level 3 are explicit. PNG compression is lossless; files can be larger than with the stock compression level. The native decoder's strict validation and color handling remain in effect. This does not add metadata support, change the encoder, or claim a speedup for animated, HDR, or higher-depth AVIF.

## Qualification

Use deterministic 3840×2160 detail and 2560×1440 gradient sRGB RGBA stills with RGB at alpha zero. Encode each once using the installed tiled lossless preset. Compare default `avifdec`, default on CPUs 4–11, and bounded dav1d variants on those CPUs with two, four or eight jobs and default, 1 or 3 PNG compression. Time decode through PNG write in private RAM. Compare all decoded RGBA samples to the originals and every non-IDAT PNG chunk to stock. Require at least 25% lower median elapsed and 15% lower median CPU, worst elapsed at least 5% below stock worst, peak RSS no more than 7% higher and at most 384 MiB, and no more than 20% or 256 KiB additional bytes (whichever is larger). Prefer compression level 3 where it passes and use fewer workers if nearly as fast.

Repeat with the exact built and installed path and options, including whitespace and leading-dash filenames. Verify the retained EFI slot after the gated Clan switch.
