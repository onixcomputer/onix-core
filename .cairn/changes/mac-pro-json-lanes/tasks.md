## JSON lane option

- [x] [serial] Probe the lane budget across two document layouts. r[onix.britton-mac-pro.json-batch]
  - Light 500-item set: stock 38.7 ms, three lanes 27.5, four 19.2, six 13.7, eight 14.3; the light set plateaus at six because launcher scratch overhead dominates.
  - Heavy exact fixtures: installed 105.9 ms / 252.7 ms, default 111.7 / 253.7, six lanes 63.7 / 150.6, eight 52.6 / 122.4. CPU at eight was 1.11× and 1.16×, peak RSS 5.33 and 15.08 MiB, and every arm produced byte-identical ordered output. Select `--lanes 1..8` with default 3.
- [x] [serial] Build the exact launcher and verify identity, gates and rejections. r[onix.britton-mac-pro.json-batch]
  - The `1lx52iyq` closure changes only the `mac-pro-json-batch` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 125. Targeted `nixfmt` passed.
  - Three exact rotations per layout gave the table above: default within 1.06× of installed, eight lanes at 0.50× and 0.48× wall, CPU ≤1.16× and RSS within 1.0×, with identical bytes at 3, 6 and 8 lanes. Lane counts 0 and 9, a dangling flag, an unknown flag and no arguments exited 64; a missing input exited 66; scratch removed.
- [x] [serial] Switch through Clan and repeat installed lane checks and rollback. r[onix.britton-mac-pro.json-batch]
  - `onix-deploy --backend clan` activated `e97f9e1d46fc` as generation 126 in the first boot slot without a reboot or new failed units. Generation 125's profile and closure, the rescue and management assets, and both slot payloads matched; this link-only change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-json-batch` is the only changed readback.
  - Three live rotations per layout. 72 × 5,000 items: installed 135.4 ms, default 142.2, six lanes 65.0, eight 52.0. 40 × 20,000: installed 256.5, default 265.2, six 140.6, eight 108.2. CPU at eight was 1.08× and 1.03×, RSS 5.33 and 15.08 MiB, and outputs were byte-identical at 3, 6 and 8 lanes. Invalid lane counts and operands still exit 64/66, and scratch was removed.
