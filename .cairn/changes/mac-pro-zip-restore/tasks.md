## Mac Pro parallel ZIP restore

- [x] [serial] Compare native ZIP readers and worker counts with verified local outputs. r[onix.britton-mac-pro.zip-restore]
  - The Gaussian GPU rewrites reduced warm elapsed time by only about 2%; neither ships. An upload/download control accounted for most of the video time.
  - In two rotated ZIP trials per arm, four workers took 61.5 ms on the log bundle and 123 ms on the library bundle, versus 313 and 597 ms with 7-Zip, 211.5 and 363.5 ms with one RIPUnzip worker, and 111.5 and 188 ms with two. Eight were faster but used twice the worker budget. File paths, executable mode, SHA-256 and truncated input checks passed. RIPUnzip does not preserve the test executable's timestamp.
- [x] [serial] Build the exact Mac-only generation and qualify the projected CLI against the baseline. r[onix.britton-mac-pro.zip-restore]
  - Four staged medians (Info-ZIP / 7-Zip / one / two / four RIPUnzip workers) were 776 / 312.5 / 208.5 / 111 / 61 ms on 15 log members, and 802.5 / 598.5 / 367 / 186 / 121.5 ms on 22 library members. Four workers used 0.220 and 0.370 CPU seconds, at most 10% more than one, and at most 5.32 MiB process peak RSS. All members, their names and types, the executable mode, unchanged archive hashes and rejection of an incomplete ZIP passed.
  - The `4wam6wgq` toplevel adds only `/etc/mac-pro-ripunzip`, pointing at the cache-signed AArch64 RIPUnzip 2.0.4 binary. The staged NAR hash, existing system profile, kernel, initrd, EFI hook, firmware and `/etc` entries matched the expected closure. Targeted `nixfmt` passed.
- [ ] [serial] Activate through Clan and verify installed throughput and retained rollback. r[onix.britton-mac-pro.zip-restore]
