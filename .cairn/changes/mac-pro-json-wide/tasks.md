# Tasks

## 1. Ship the measured wide mode

- [x] [serial] Add `--bank wide`, build, and verify output identity and wall time. r[onix.britton-mac-pro.json-batch]
  - The `31giy7fw` closure changes only the JSON reporter; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 165. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations on the 72-document fixture: 27.9 → 19.1 ms (0.684×), CPU 0.149 → 0.161 s, output sha256 b5df9131eead430f… identical at 360 bytes.
- [ ] [serial] Deploy generation 166 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair on the 72-document fixture: byte-identical output, wall at most 0.9x.
