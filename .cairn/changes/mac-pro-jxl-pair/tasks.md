## Paired JPEG XL pack

- [x] [serial] Probe serial versus dual-bank packs. r[onix.britton-mac-pro.jpeg-xl-pair]
  - Two 24MP JPEGs: serial 0.6 ms / 1.24 s CPU / 606 MiB; paired 0.3 / 1.28 / 606 (0.507×). Combined digests matched and sizes were 3572104/3704935, so ship the pair with eight workers per bank.
- [x] [serial] Build the exact launcher and verify byte identity, rejection handling and cancellation. r[onix.britton-mac-pro.jpeg-xl-pair]
  - The `flhbgz69` closure adds only the `mac-pro-jpeg-xl-pair` profile command; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 138. Targeted `nixfmt` and the ShellCheck launcher build passed.
  - Two exact rotations on two 24MP JPEGs: serial 528.7 ms / 1.19 s CPU vs paired 299.4 / 1.22 (0.566×), combined archive digest identical, sizes 3572104/3704935. Both archives restored to their source JPEGs byte-for-byte. Wrong operand counts, unknown flags and duplicate outputs exited 64; an existing output, a missing input and a non-JPEG file exited 66.
- [ ] [serial] Switch through Clan and repeat installed pair checks and rollback. r[onix.britton-mac-pro.jpeg-xl-pair]
