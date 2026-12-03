## Operator use

For static, non-interlaced 16-bit grayscale PNG files with distinct basenames:

```bash
out=$(mktemp -d) && taskset -c 4-11 /etc/mac-pro-oxipng/bin/oxipng \
  -o 2 --zc 10 --nx --threads 2 --dir "$out" -- gray-1.png gray-2.png
```

Use a fresh output directory. The command writes copies rather than changing the inputs. Check its exit status before using the outputs. `--nx` prevents pixel-format reductions; the recipe does not use `--alpha`, `--scale16` or metadata stripping. This setting is qualified for the grayscale workload below, not animated PNGs or 8-bit RGBA batches. The package has no effect on FFmpeg or on scheduling outside this invocation.

## Qualification

Use two image pairs, a 2560×1440 patterned grayscale batch and a 2048×1536 depth-map batch with steps and low-bit texture. Compare OptiPNG `-o2 -nx` and Oxipng with one and two workers on the same `4-11` mask, rotating four trials. Time only complete optimizer processes, including output to private RAM scratch. Require at least 35% lower median elapsed time than OptiPNG and 15% lower than one-worker Oxipng in both batches, no increase in median CPU time versus OptiPNG, peak RSS at most 512 MiB, and no output more than 2% larger than its OptiPNG control. Independently verify every output's 16-bit decoded sample digest, IHDR, chunk CRCs, gamma, density and text metadata; the inputs must stay byte-identical. Check paths with spaces and rejection of an invalid PNG. Qualify the signed binary resolved from the candidate's `/etc` link before activation and repeat with the installed path after the Clan switch.
