## Mac Pro parallel GNU find

- [x] [serial] Measure exact file enumeration and select a bounded worker budget. r[onix.britton-mac-pro.parallel-find]
  - Native fd and ripgrep matched all paths but missed the CPU or elapsed gates. Six rotated GNU find / one-shard / four-shard medians were 36 / 55.5 / 22 ms for the build tree and 34.5 / 44 / 22.5 ms for the media tree. Four workers passed at 40 and 35 ms of summed process CPU. Eight also passed but did not reduce median elapsed.
- [x] [serial] Build the exact Mac-only launcher and verify fail-closed and boundary behavior. r[onix.britton-mac-pro.parallel-find]
  - Targeted `nixfmt` and the ShellCheck build passed. The `n2jdaf6g` closure adds only the launcher link; all prior profile, `/etc`, kernel, initrd, firmware and boot-hook inputs match generation 97. The pinned Bash, GNU find, GNU awk and coreutils already exist on the host.
  - Six staged rotations gave stock / one-shard / built-launcher medians of 36 / 52 / 18.5 ms and 33 / 57 / 18 ms. The exact launcher matched both manifests, rejected missing, unreadable and invalid scratch paths without records, handled an empty tree, and matched stock exclusion of a first-level foreign filesystem in a private mount namespace.
- [ ] [serial] Switch through Clan and verify installed manifests and the previous EFI slot. r[onix.britton-mac-pro.parallel-find]
