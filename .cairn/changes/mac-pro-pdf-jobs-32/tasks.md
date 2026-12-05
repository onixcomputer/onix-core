# Tasks

## 1. Ship the measured job count

- [x] [serial] Raise the default and range, build, and verify page PNG identity and wall time. r[onix.britton-mac-pro.pdf-jobs-32]
  - The `lzkfvi1v` closure changes only the PDF launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 158. `bash -n` and the ShellCheck build passed.
  - Two five-rotation launcher pairs on the 48-page fixture: 1724.9 → 1588.4 ms (0.921×) and 1715.9 → 1565.6 ms (0.912×); page PNG sha256 17360ce9253382c8… identical at 41,501,184 bytes each.
- [ ] [serial] Deploy generation 159 through Clan and verify live plus rollback.

## Verification

- [x] Exact launcher pair over the 48-page fixture: page PNG digests identical and wall at most 0.95x.
