# Tasks

## 1. Ship the measured wide mode

- [x] [serial] Add `--bank wide`, build, and verify sorted bytes and wall time. r[onix.britton-mac-pro.manifest-sort]
  - The `mzvn8zpz` closure changes only the sort launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 169. `bash -n`/ShellCheck passed.
  - Three exact launcher rotations on the 64 MiB manifest: 373.4 → 302.5 ms (0.810×); CPU 0.536 → 0.555 s; peak RSS 135,136 → 135,232 KiB; sorted bytes sha256 cfd4d4204f721cfd… identical. The screen used a non-C locale and was slower in absolute terms; the launcher's `LC_ALL=C` is the receipt.
- [x] [serial] Deploy generation 170 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `9b05003d321e` as generation 170 in the first boot slot without a reboot or new failed units. Generation 169's profile and closure, kernel, initrd, firmware and boot hook matched; the sort launcher is the only changed readback.
  - Two live rotations after activation: banked 0.358/0.374 s against wide 0.298/0.305 s, sorted bytes sha256 cfd4d4204f721cfd… identical and RSS unchanged.

## Verification

- [x] Exact launcher pair on the 64 MiB manifest: identical sorted bytes, RSS within the bound, wall at most 0.9x.
