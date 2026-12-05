# Tasks

## 1. Ship the measured job count

- [x] [serial] Raise the default and cap, build, and verify page PNG identity and wall time. r[onix.britton-mac-pro.pdf-jobs]
  - The `bsda3ycv` closure changes only the PDF launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 155. Targeted `bash -n` and the ShellCheck build passed.
  - Three exact rotations on the 16-page 1200x1600 fixture: 1079.9 → 594.0 ms (0.550×); concatenated page PNG sha256 identical at 13833728 bytes.
- [x] [serial] Deploy generation 156 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `4ff8cb0d8cc8` as generation 156 in the first boot slot without a reboot or new failed units. Generation 155's profile and closure, kernel, initrd, firmware and boot hook matched; the PDF launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit because trunk carries other agents' uncommitted edits; the clone's toplevel matched the qualified closure. Live 16-page fixture at 582 ms with the pair's page PNG digest.

## Verification

- [x] Exact pair: the installed launcher and the candidate over one 16-page fixture. Page PNG digests must match and wall must be at most 0.75x.
