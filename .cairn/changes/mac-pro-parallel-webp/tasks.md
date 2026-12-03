## Mac Pro parallel lossless WebP

- [x] [serial] Measure independent lossless RGBA encoding on the physical core banks. r[onix.britton-mac-pro.parallel-webp]
  - Separate GPU trials did not qualify: blue-noise dither missed code fidelity and 4K RSS; ordered direct conversion failed the legal-range check; four-pass OpenCL mask cleanup fell below 1080p60. These variants do not ship.
  - The two WebP pairs passed. Serial / unpinned / banked medians were 1.094 / 0.535 / 0.543 s and 4.125 / 2.078 / 2.062 s. Both parallel arms produced exactly the serial WebP bytes. Native and independent decoders recovered every RGBA byte.
- [x] [serial] Build and qualify the exact Mac-only native encoder link. r[onix.britton-mac-pro.parallel-webp]
  - Four exact runs gave 1.072 / 0.541 / 0.542 s and 4.128 / 2.074 / 2.067 s (serial / unpinned / banked). The banked arm used no more median CPU and no more than 3.1% extra summed peak RSS. Both decoders, alpha and hidden RGB, dimensions and exact WebP digests passed.
  - The `lpcs6cbx` toplevel adds only `/etc/mac-pro-cwebp`, pointing to the cache-signed native libwebp 1.6.0 binary. Kernel, initrd, boot hook, firmware, profile commands and runtime and management units match generation 73. Targeted formatting and guard syntax passed.
- [x] [serial] Activate through Clan and verify installed performance and rollback. r[onix.britton-mac-pro.parallel-webp]
  - `onix-deploy --backend clan` activated `8ad092e54c96` as generation 74 in EFI slot 1 without a reboot or new failed units. Generation 73's profile and slot 2 payload, rescue files, storage and management, and prior media presets matched the baseline.
  - Four installed serial / unpinned / banked medians were 1.070 / 0.546 / 0.532 s and 4.137 / 2.075 / 2.070 s. The banked CPU medians were 1.053 and 4.119 s and the largest summed peak was 368.21 MiB. Identical WebP outputs and both full RGBA readbacks matched staging, including hidden RGB. The transient workload and RAM scratch were removed.
