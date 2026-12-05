## JXL restore threads

- [x] [serial] Probe restore threads on a 24MP reconstructed-JPEG archive. r[onix.britton-mac-pro.jpeg-xl]
  - 1 0.4 ms / 0.40 s CPU / 98 MiB; 2 0.3 / 0.42 / 99; 4 0.2 / 0.43 / 100; 8 0.2 / 0.52 / 102. Every arm reconstructed the original JPEG exactly, so restore at eight threads.
- [x] [serial] Build the exact launcher and verify reconstruction, gates and rejections. r[onix.britton-mac-pro.jpeg-xl]
  - The `cjls20ms` closure changes only the profile `mac-pro-jpeg-xl` link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 134. Targeted `nixfmt` passed.
  - Three exact rotations on a 24MP archive: installed 263.4 ms / 0.41 s CPU / 99 MiB vs new 165.7 / 0.52 / 101 (0.629× wall). Both arms reconstructed the source JPEG byte-for-byte; garbage input was rejected and invalid selectors exited 64.
- [ ] [serial] Switch through Clan and repeat installed restore checks and rollback. r[onix.britton-mac-pro.jpeg-xl]
