# Tasks

## 1. Ship the measured process count

- [x] [serial] Change the launcher, build, and verify member identity, size and wall time. r[onix.britton-mac-pro.zip-artifact-fast]
  - The `v704ybyx` closure changes only the artifact launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 168. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations on the 512 MiB fixture: 676.0 → 159.5 ms (0.236×); CPU 1.51 → 2.14 s; size +0.0002%; one valid member with the input-equal SHA-256.
- [ ] [serial] Deploy generation 169 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair on the 512 MiB fixture: valid member, digest equal, size within 1.2%, wall at most 0.5x.
