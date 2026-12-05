# Tasks

## 1. Ship the boot parameter

- [x] [serial] Add the parameter, build, and verify the generation's kernel-params file. r[onix.britton-mac-pro.apst-off]
  - The `shbzc9j9` toplevel's `kernel-params` reads `... nvme_apple.flush_interval=0 nvme_core.default_ps_max_latency_us=0 root=fstab ...`; no other boot or service input changed.
- [x] [serial] Deploy generation 177 through Clan and verify the installed command line plus rollback.
  - `onix-deploy --backend clan` activated `c5677e1f6486` as generation 177 in the second boot slot without a reboot or new failed units. Generation 176's profile and closure remain installed; `/nix/var/nix/profiles/system/kernel-params` reads `... nvme_core.default_ps_max_latency_us=0 ...`.
  - The running kernel still reports the module default `100000` and `/proc/cmdline` lacks the option, as expected: the parameter applies when the controller probes at the next boot. Generation 176 is the rollback if the boot-time state misbehaves.

## Verification

- [ ] The deployed generation's kernel-params contains the option; the
  behavioral latency check is recorded for the next boot.
