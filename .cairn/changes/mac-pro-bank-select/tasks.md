## Mac Pro render bank selectors

- [x] [serial] Measure paired renders and select the selector contract. r[onix.britton-mac-pro.x264] r[onix.britton-mac-pro.x265] r[onix.britton-mac-pro.av1] r[onix.britton-mac-pro.avif]
  - Three rotated pair trials: one 1080p x264 render alone 302.3 ms; two on bank 0 together 480.2 ms (1.59×); one on each bank 315.7 ms (1.04×), with summed CPU 3.29 s versus 3.44 s. Splitting the pair is 1.9× the pair throughput.
  - Batch AVIF lanes were also measured in the same pass (sequential 873.0 ms, two lanes of four jobs 899.5, four lanes of two 1077.6) and rejected; a single banked stream already saturates the encoder. Select the optional `--bank` flag with bank 0 as the default.
- [x] [serial] Build the exact launchers and verify both banks and pair throughput. r[onix.britton-mac-pro.x264] r[onix.britton-mac-pro.x265] r[onix.britton-mac-pro.av1] r[onix.britton-mac-pro.avif]
  - The `ah8gzvx4` closure changes only the four launcher links; every other `/etc` entry, the profile, kernel, initrd, firmware and boot hook matched generation 117. Targeted `nixfmt` passed.
  - Four rotated pair trials of two 1080p renders: both on bank 0 took 502.3 ms with 3.41 s CPU; one per bank took 327.3 ms with 3.52 s CPU (65% wall, 3% more CPU). Default and `--bank 1` outputs matched for all four launchers — x264 and x265 at 37.709 dB, AV1 at 38.680 dB, AVIF byte-identical. Invalid bank, bare `--bank` and missing arguments each exited 64.
- [ ] [serial] Switch through Clan and repeat the installed bank checks and rollback. r[onix.britton-mac-pro.x264] r[onix.britton-mac-pro.x265] r[onix.britton-mac-pro.av1] r[onix.britton-mac-pro.avif]
