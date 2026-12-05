# Tasks

## 1. Ship the measured wide mode

- [x] [serial] Add `--bank wide`, build, and verify output identity and wall time. r[onix.britton-mac-pro.json-batch]
  - The `31giy7fw` closure changes only the JSON reporter; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 165. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations on the 72-document fixture: 27.9 → 19.1 ms (0.684×), CPU 0.149 → 0.161 s, output sha256 b5df9131eead430f… identical at 360 bytes.
- [x] [serial] Deploy generation 166 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `65def14451b2` as generation 166 in the first boot slot without a reboot or new failed units. Generation 165's profile and closure, kernel, initrd, firmware and boot hook matched; the JSON reporter link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Two live rotations: banked 0.0295 ms and 0.0282 against wide 0.0194 and 0.0192 s (0.66-0.68×), output sha256 unchanged.

## Verification

- [x] Exact launcher pair on the 72-document fixture: byte-identical output, wall at most 0.9x.
