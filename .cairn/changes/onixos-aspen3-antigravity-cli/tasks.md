## Phase 1: Implement

- [x] [serial] Add the `antigravity-cli` OnixOS module and its aspen3 instance, and register the module in `onixos/tests.ncl`. r[onix.onixos.aspen3.antigravity_cli]
- [x] [serial] Add `antigravity-cli` to aspen3's package index and catalog lock with the NAR's BLAKE3 and SHA-256. r[onix.onixos.aspen3.antigravity_cli.locked]

## Phase 2: Build, activate, verify

- [ ] [serial] Build aspen3's generation with Mantle and compare it with the running generation. r[onix.onixos.aspen3.antigravity_cli]
- [ ] [serial] Import and activate the generation on aspen3, then run `agy --help` from a login shell. r[onix.onixos.aspen3.antigravity_cli.path]
