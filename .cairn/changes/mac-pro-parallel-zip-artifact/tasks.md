## Mac Pro parallel single-artifact ZIP

- [x] [serial] Measure compatible ZIP creation with the native workers and independent reader. r[onix.britton-mac-pro.parallel-zip-artifact]
  - Multi-file 7-Zip did not qualify: fast Deflate enlarged the source bundle 17.6%, while normal Deflate used much more CPU. Nothing from that screen ships.
  - Single-member ZIP through the existing native pigz passed at two workers, the smallest tested passing budget. Info-ZIP, native one-worker and native two-worker medians were 760 / 290 / 156 ms on the tar, and 2466 / 1406 / 723 ms on mixed binary. Every member CRC and digest passed; size stayed within 1.2% of Info-ZIP.
- [x] [serial] Build the exact Mac-only generation and qualify the literal arguments. r[onix.britton-mac-pro.parallel-zip-artifact]
  - Four rotated runs with the exact options gave 744 / 279 / 160 ms and 2475 / 1406 / 719 ms for Info-ZIP, native one worker and native two workers. CPU time versus Info-ZIP was 0.742 → 0.393 and 2.471 → 1.560 s. Peak process RSS was under 25 MiB. Both independent ZIP round-trips reproduced the fixture digests.
  - The `l5qdhxbc` toplevel adds only `/etc/mac-pro-zip-artifact.opts`. Existing native writer, commands, kernel, initrd, EFI hook, firmware, management and runtime units match generation 70. Targeted formatting and guard syntax checks passed.
- [ ] [serial] Activate through Clan and verify installed packing and the retained recovery payload. r[onix.britton-mac-pro.parallel-zip-artifact]
