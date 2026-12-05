# Tasks

## 1. Ship the measured thread count

- [x] [serial] Change the preset, build, and verify transcript identity and wall time. r[onix.britton-mac-pro.whisper-cpu-banks]
  - The `s1qvfn4v` closure changes only the preset file; the CLI, profile, kernel, initrd, firmware and boot hook matched generation 161.
  - Three exact paired rotations: 675.2 → 465.3 ms (0.689×); CPU 5.55 → 5.97 s; both streams' transcript sha256 f0af4430188221fd… identical. Single-stream screen: 0.666 → 0.462 ms (0.693×) with identical text.
- [ ] [serial] Deploy generation 162 through Clan and verify live plus rollback.

## Verification

- [x] Exact pair over the two-stream fixture: transcripts identical per stream and wall at most 0.80x.
