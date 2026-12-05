# Tasks

## 1. Ship the measured thread count

- [x] [serial] Change the preset, build, and verify frames, RSS and wall time. r[onix.britton-mac-pro.gblur]
  - The `8988fbwg` closure changes only the gblur opts file; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 170.
  - Three exact opts rotations under taskset 4-11: 1080p60 1.157 → 1.065 s (0.921×), 4K30 2.307 → 2.007 s (0.870×); CPU 4.93→5.16-5.46 and 10.12→10.33-10.61 s; RSS unchanged; framemd5 identical on both clips.
- [x] [serial] Deploy generation 171 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `5577e832f5fe` as generation 171 in the second boot slot without a reboot or new failed units. Generation 170's profile and closure, kernel, initrd, firmware, boot hook and other option files matched; `/etc/mac-pro-gblur.opts` is the only changed readback.
  - Two live rotations with the installed opts: 1080p 1.037-1.060 s against the pre-deploy 1.157 s, 4K 1.991-2.045 s against 2.307 s; framemd5 identical on both clips.

## Verification

- [x] Exact opts pair on both clips: identical framemd5, RSS unchanged, wall at most 0.95x (0.92x at 4K).
