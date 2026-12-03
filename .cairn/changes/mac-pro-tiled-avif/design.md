## Operator use

Use Bash and an 8-bit sRGB RGBA PNG still without a conflicting ICC profile:

```bash
mapfile -t opts < /etc/mac-pro-avif-lossless.opts &&
  /etc/mac-pro-avifenc "${opts[@]}" ./input.png ./output.avif
```

The preset uses libaom with four jobs, speed 8, row multithreading and a fixed 2×2 tile grid. It sets full-range 4:4:4 with CICP 1/13/0 (sRGB transfer and identity matrix), encodes color and alpha losslessly, and refuses an existing destination. It does not claim metadata parity or apply to animated AVIF, higher-depth inputs, or HDR.

## Qualification

Use deterministic textured 3840×2160 and gradient 2560×1440 RGBA stills, both with nonzero RGB behind alpha zero. Rotate four repeats each with 1, 4 and 8 jobs, all other arguments identical. Require four jobs to reduce median elapsed time by at least 20%, use no more than 20% extra median CPU or 35% extra peak RSS, stay below 768 MiB RSS, and write no more than 2% extra bytes. Require repeatable output for each worker count, exact decoded dimensions and RGBA via both libaom and dav1d, and unchanged input files. Confirm the installed overwrite guard independently of the timed runs. The AVIF stream need not be identical across worker counts.
