## Mac Pro native build fanout

- [x] [serial] Compare real native daemon builds with three and four workers per job. r[onix.britton-mac-pro.native-build-fanout]
  - Three rotated runs per arm with six jobs gave solo build medians of 11.556 → 8.662 s and overlapping build medians of 11.560 → 9.859 s. The concurrent foreground encode took 2.152 → 1.439 s. Builders reported the intended hint and daemon cgroup; object and encode digests matched. All gates passed.
  - The separate write-cap screen did not qualify: 4.75 and 5.5 GB/s caps retained too little bulk write throughput without enough foreground improvement. Leave NVMe queues and controls unchanged.
- [x] [serial] Build the exact Mac-only generation and verify the daemon and boot inputs. r[onix.britton-mac-pro.native-build-fanout]
  - The `j63m9pl9r8qfnc5cjp3f15biv8znhnvy` candidate changes only `cores = 3` to `cores = 4` in `nix.conf` and updates the daemon restart trigger. The six-job limit, CPU weight 50, idle I/O, system packages, kernel, initrd, firmware, EFI hook, resource slices and management units matched generation 31. `nixfmt` passed.
- [ ] [serial] Activate through Clan from main; verify the default without a client override and confirm the recovery and responsiveness gates. r[onix.britton-mac-pro.native-build-fanout]
