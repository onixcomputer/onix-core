## Mac Pro CPU performance counters

- [x] [serial] Verify user-space cycles and instructions on both live Apple PMUs with the same work and the existing policy. r[onix.britton-mac-pro.cpu-pmu]
  - Generation 18 with `perf` 7.3.1 counted user-space events on CPUs 0, 4, 12, and 16 in twelve runs of a fixed 512 MiB in-memory SHA-256 workload. Each digest matched, and both events ran for at least 99% of the measured interval. E-core and P-core medians were 1,625 and 2,394 MiB/s respectively with about 1.079 billion instructions per run. The unprivileged kernel-event control was denied at `perf_event_paranoid=2`.
- [x] [serial] Prebuild the exact Mac-only toplevel with identical boot, policy, and management inputs. r[onix.britton-mac-pro.cpu-pmu]
  - The AArch64 toplevel links the same signed `perf` binary qualified above. Kernel, initrd, firmware, sysctl files, existing commands, decoder slices, read-ahead unit, and pinned management units and keys matched generation 18. Targeted `nixfmt` passed.
- [x] [serial] Switch from main through Clan, verify the installed counter path and preserve the previous boot slot. r[onix.britton-mac-pro.cpu-pmu]
  - `onix-deploy --backend clan` activated generation 19 from `74e2681aed49` in slot 2 without a reboot or new failed units. Pinned SSH, routes, device policy, and generation 18's slot 1 payload matched the baseline. Canonical Cairn validation and all three lifecycle gates passed.
  - The installed command returned both hardware counters on all four selected cores, with identical hashes. Live E-core and P-core medians were 1,636 and 2,386 MiB/s for this workload. The non-root kernel event remained denied at `perf_event_paranoid=2`.
