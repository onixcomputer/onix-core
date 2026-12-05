## Mac Pro explicit large-file search

- [x] [serial] Measure native search paths and select an explicit-file optimization. r[onix.britton-mac-pro.bulk-grep]
  - Recursive ripgrep and GNU sharding matched results but missed the CPU bound on 12,296 files. Do not ship a recursive default. The explicit-file trial uses separate 96-file trace and 48-file binary asset fixtures.
  - With launcher validation and staging included, three mapped workers gave stock / pinned stock / exact-shape medians of 29.684 / 29.700 / 18.257 ms and 97.704 / 89.804 / 17.333 ms. Median CPU was 29.481 → 35.096 and 97.375 → 33.646 ms. Two mapped workers passed narrowly at 22.009 ms on traces, while four had higher peak RSS. Automatic I/O variants missed at least one gate; choose three mapped workers.
- [x] [serial] Build the exact Mac-only command and verify byte, error and scratch behavior. r[onix.britton-mac-pro.bulk-grep]
  - The `svkhmay3` closure adds only `/etc/mac-pro-bulk-grep`. It depends on the locked signed AArch64 ripgrep package, which was copied to the host with matching NAR hash and binary digest. Existing `/etc`, profile, kernel, initrd, firmware and boot hook matched generation 104. Targeted `nixfmt` and ShellCheck passed.
  - Twelve exact rotations gave stock / stock on 4–11 / launcher medians of 29.09 / 38.60 / 17.73 ms and 88.02 / 88.51 / 17.79 ms; peak launcher RSS was 18.81 and 30.05 MiB. Both full path manifests matched, as did empty results, prefix literals, no-newline literals, missing, unreadable and directory inputs, and scratch cleanup after failure.
- [ ] [serial] Switch through Clan and repeat installed search and rollback verification. r[onix.britton-mac-pro.bulk-grep]
