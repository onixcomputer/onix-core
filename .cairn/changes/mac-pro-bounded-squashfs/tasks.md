## Mac Pro bounded SquashFS builds

- [x] [serial] Measure one, two and four workers against reproducible package images on the M2 Ultra. r[onix.britton-mac-pro.bounded-squashfs]
  - Four rotated builds measured one → two workers at 646.785 → 334.811 ms for Mesa and 368.914 → 204.057 ms for systemd and FFmpeg. Two-worker peak RSS stayed below 100 MiB; image SHA-256 and extracted files and symlinks matched. Four workers also passed, but two was the smallest tested passing budget.
  - The stock SHA-512 command already matched or beat native OpenSSL; masking OpenSSL's SHA-512 capability confirmed hardware dispatch but provided no reason to change tools. OpenMP wait-only trials missed the CPU target, and four-worker passive teams increased compute p95. No changes from either screen ship here.
- [x] [serial] Build the exact Mac-only generation and repeat the image, extraction and profile checks. r[onix.britton-mac-pro.bounded-squashfs]
  - The `8rmmd747` generation adds `mksquashfs`, `unsquashfs`, `sqfscat` and `sqfstar` from the exact measured AArch64 package. Other command links, media presets, kernel, initrd, firmware, EFI hook, mounts, resource controls and management inputs matched generation 58. Targeted `nixfmt` and the system build passed.
  - The exact tools measured 645.517 → 339.398 ms for Mesa and 379.870 → 215.266 ms for systemd and FFmpeg. Peak RSS was 96.4 MiB. Both image digests and the complete unprivileged extraction checks matched screening.
- [ ] [serial] Activate via Clan from main and repeat the image workload with the installed tools and rollback verification. r[onix.britton-mac-pro.bounded-squashfs]
