## Mac Pro parallel lossless WebP

- [x] [serial] Measure independent lossless RGBA encoding on the physical core banks. r[onix.britton-mac-pro.parallel-webp]
  - Separate GPU trials did not qualify: blue-noise dither missed code fidelity and 4K RSS; ordered direct conversion failed the legal-range check; four-pass OpenCL mask cleanup fell below 1080p60. These variants do not ship.
  - The two WebP pairs passed. Serial / unpinned / banked medians were 1.094 / 0.535 / 0.543 s and 4.125 / 2.078 / 2.062 s. Both parallel arms produced exactly the serial WebP bytes. Native and independent decoders recovered every RGBA byte.
- [x] [serial] Build and qualify the exact Mac-only native encoder link. r[onix.britton-mac-pro.parallel-webp]
  - Four exact runs gave 1.072 / 0.541 / 0.542 s and 4.128 / 2.074 / 2.067 s (serial / unpinned / banked). The banked arm used no more median CPU and no more than 3.1% extra summed peak RSS. Both decoders, alpha and hidden RGB, dimensions and exact WebP digests passed.
  - The `lpcs6cbx` toplevel adds only `/etc/mac-pro-cwebp`, pointing to the cache-signed native libwebp 1.6.0 binary. Kernel, initrd, boot hook, firmware, profile commands and runtime and management units match generation 73. Targeted formatting and guard syntax passed.
- [ ] [serial] Activate through Clan and verify installed performance and rollback. r[onix.britton-mac-pro.parallel-webp]
