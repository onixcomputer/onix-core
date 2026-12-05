## Operator use

```bash
mac-pro-par2 --bank 1 create -q -r10 ./set.par2 ./data.bin
mac-pro-par2 verify -q ./set.par2
```

All arguments after the optional bank selector are passed to `par2` unchanged, so create, verify and repair work as before. Default is bank 0 (CPUs 4–11); `--bank 1` selects 16–23. An unknown bank or no arguments exits 64. Output files are identical to stock par2; the gain is CPU headroom, not shorter wall time, and the measured numbers are for 256 MiB with 200 blocks and 10% redundancy.

## Qualification

Use a deterministic 256 MiB random file. Compare stock `par2 create -b200 -r10`, the wrapper on bank 0 and the wrapper on bank 1 with six rotated repetitions. Require byte-identical PAR2 sets across arms, wall time within 2% of stock, at least 20% lower median CPU, and successful `par2 verify`. Check that `--bank 2` and no arguments exit 64. Repeat with the exact staged and installed wrapper and preserve the previous EFI slot through the gated Clan switch.
