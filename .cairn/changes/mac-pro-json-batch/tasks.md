## Mac Pro three-lane JSON reporting

- [x] [serial] Compare contiguous lane budgets and select the smallest passing count. r[onix.britton-mac-pro.json-batch]
  - Six rotated trials. Stock `jq` / lane1 / lane2 / lane3 / lane4 / lane5 / lane6 elapsed medians were 413.5 / 425.4 / 226.4 / 162.3 / 131.2 / 101.2 / 85.7 ms for 72 documents and 455.7 / 475.8 / 258.3 / 176.1 / 138.8 / 126.2 / 97.4 ms for 40 larger ones. Median CPU was 412 → 455 and 454 → 495 ms at three lanes (1.10× and 1.09×).
  - Lane two passed but left time on the table; lane four and above exceeded the 12% CPU bound on at least one layout. Every lane count produced byte-identical ordered output. Select three lanes.
- [x] [serial] Build the exact Mac-only reporter and verify ordering and failure behavior. r[onix.britton-mac-pro.json-batch]
  - The `badkgn1y` closure adds only `/etc/mac-pro-json-batch`. Existing `/etc`, profile and jq, kernel, initrd, firmware and boot hook matched generation 105. Targeted `nixfmt` and ShellCheck passed.
  - Six exact rotations gave stock → reporter medians of 412.1 → 152.9 ms and 467.2 → 175.1 ms; median CPU was 410.9 → 438.3 and 465.7 → 497.0 ms, and peak RSS was unchanged at 6.08 and 9.83 MiB. Both ordered outputs matched byte-for-byte. Missing program and files, stdin, directories, and invalid JSON all failed with empty stdout, and scratch directories were removed.
- [ ] [serial] Switch through Clan and repeat installed reporting and rollback checks. r[onix.britton-mac-pro.json-batch]
