## Mac Pro AV1 CPU banks

- [x] [serial] Compare both Apple decoders with unrestricted, shared performance-core and disjoint CPU placement. r[onix.britton-mac-pro.av1-cpu-banks]
  - Three rotated pairs per arm gave 10.559, 10.172 and 10.104 s elapsed and 49.079, 38.701 and 35.753 s summed CPU time respectively. Both decoder slots used the expected masks. Encoded video packet digests, decoded frames and BT.709 metadata matched.
- [x] [serial] Stage the exact Mac-only generation and verify the AV1, H.264 and shader-cache paths. r[onix.britton-mac-pro.av1-cpu-banks]
  - The `gn74mvsz` generation changes only `mac-pro-avd-run` among profile commands. FFmpeg, the HDR filter, device slices, tmpfiles rules, kernel, initrd, firmware, boot hook, mounts, Nix settings and management inputs matched generation 44. Bash syntax and launcher build checks passed.
  - In four rotated pairs per arm, the exact launcher reduced summed CPU time from 49.074 to 35.855 s and elapsed time from 10.534 to 10.102 s. Both disjoint masks, the unflagged mask, AV1 packet and decoded frame digests, and 1080p BT.709 metadata matched the screen. Caching composed with banked AV1, H.264 matched its prior digest, and invalid selectors failed before launch.
- [ ] [serial] Switch through Clan from main and verify the installed placement and retained EFI payload. r[onix.britton-mac-pro.av1-cpu-banks]
