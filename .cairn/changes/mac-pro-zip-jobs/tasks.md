# Tasks

## 1. Ship the measured process count

- [x] [serial] Change the launcher, build, and verify member identity, size and wall time. r[onix.britton-mac-pro.zip-artifact-fast]
  - The `v704ybyx` closure changes only the artifact launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 168. `bash -n`/ShellCheck passed.
  - Five exact launcher rotations on the 512 MiB fixture: 676.0 → 159.5 ms (0.236×); CPU 1.51 → 2.14 s; size +0.0002%; one valid member with the input-equal SHA-256.
- [x] [serial] Deploy generation 169 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `6f455ca3953f` as generation 169 in the second boot slot without a reboot or new failed units. Generation 168's profile and closure, kernel, initrd, firmware, boot hook and pigzFast matched; the artifact launcher is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Two live rotations: 0.153 and 0.132 s against the pre-deploy 0.676 s, one valid member with the input-equal SHA-256 and a 0.0002% size change.

## Verification

- [x] Exact launcher pair on the 512 MiB fixture: valid member, digest equal, size within 1.2%, wall at most 0.5x.
