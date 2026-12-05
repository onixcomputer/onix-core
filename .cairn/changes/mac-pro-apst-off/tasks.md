# Tasks

## 1. Ship the boot parameter

- [x] [serial] Add the parameter, build, and verify the generation's kernel-params file. r[onix.britton-mac-pro.apst-off]
  - The `shbzc9j9` toplevel's `kernel-params` reads `... nvme_apple.flush_interval=0 nvme_core.default_ps_max_latency_us=0 root=fstab ...`; no other boot or service input changed.
- [ ] [serial] Deploy generation 177 through Clan and verify the installed command line plus rollback.

## Verification

- [ ] The deployed generation's kernel-params contains the option; the
  behavioral latency check is recorded for the next boot.
