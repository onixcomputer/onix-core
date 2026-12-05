# Tasks

## 1. Ship the measured job count

- [x] [serial] Raise the default and range, build, and verify page PNG identity and wall time. r[onix.britton-mac-pro.pdf-jobs-32]
  - The `lzkfvi1v` closure changes only the PDF launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 158. `bash -n` and the ShellCheck build passed.
  - Two five-rotation launcher pairs on the 48-page fixture: 1724.9 → 1588.4 ms (0.921×) and 1715.9 → 1565.6 ms (0.912×); page PNG sha256 17360ce9253382c8… identical at 41,501,184 bytes each.
- [x] [serial] Deploy generation 159 through Clan and verify live plus rollback.
  - `onix-deploy --backend clan` activated `c17192c3e1ac` as generation 159 in the second boot slot without a reboot or new failed units. Generation 158's profile and closure, kernel, initrd, firmware and boot hook matched; the PDF launcher link is the only changed readback.
  - The deploy ran from a shared clone at the change commit; its toplevel matched the qualified closure. Three live rotations after activation: 1525.4 ms against the pre-deploy installed 1715.9 ms (0.889×) with the 16-job baseline's page digest and 41,501,184 bytes.

## Verification

- [x] Exact launcher pair over the 48-page fixture: page PNG digests identical and wall at most 0.95x.
