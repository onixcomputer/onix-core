## Withdraw the Mac Pro SHA-256 bank pin

- [x] [serial] Record the live failure and restore the previous launcher. r[onix.britton-mac-pro.sha-batch]
  - Three live samples of six rotations on four 256 MiB files: unpinned wall/CPU 138.1/503, 137.8/515 and 138.1/514 ms; pinned default 138.7/515, 136.3/507 and 138.8/517; pinned bank 1 137.6/509, 142.3/522 and 137.0/501. The staged 171 → 139 ms difference did not reproduce.
  - Revert the two configuration edits so the rebuilt wrapper matches the pre-change derivation, then deploy and confirm the installed command has no `--bank` handling.
  - Generation 122 deployed from `430b120993cb` (with spec-wording fixes `e89b967ca4`, `379ffea07a`) in EFI slot 1 without a reboot or new failed units. The rebuilt wrapper is byte-identical to the pre-change store path `lh7wgw72`, generation 121 and slot 2 remain intact, `--bank 2` returns 66, and hashing with and without `--` matches stock `sha256sum` output.
