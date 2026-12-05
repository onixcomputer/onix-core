# Tasks

## 1. Ship the measured job count

- [x] [serial] Raise the default and cap, build, and verify page PNG identity and wall time. r[onix.britton-mac-pro.pdf-jobs]
  - The `bsda3ycv` closure changes only the PDF launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 155. Targeted `bash -n` and the ShellCheck build passed.
  - Three exact rotations on the 16-page 1200x1600 fixture: 1079.9 → 594.0 ms (0.550×); concatenated page PNG sha256 identical at 13833728 bytes.
- [ ] [serial] Deploy generation 156 through Clan and verify live plus rollback.

## Verification

- [x] Exact pair: the installed launcher and the candidate over one 16-page fixture. Page PNG digests must match and wall must be at most 0.75x.
