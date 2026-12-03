## Mac Pro build CPU weight

- [x] [serial] Measure weighted build contention without a hard CPU cap. r[onix.britton-mac-pro.nix-build-weight]
  - At weights 100, 50 and 25, foreground encode medians were 2039, 1692 and 1627 ms under the same 24-worker native compilation load. Compile medians were 10007, 10103 and 10005 ms under overlap, and 8899, 8954 and 8927 ms alone. Object and encode digests matched. Weight 50 was the highest passing weight.
- [x] [serial] Build the exact Mac-only generation and compare daemon, boot and management inputs. r[onix.britton-mac-pro.nix-build-weight]
  - The `m31jm68an0n0sffgvs0g8a8h1zh466f0` closure adds exactly `CPUWeight=50` to the daemon drop-in. The rest of that unit, Nix configuration, profile, kernel, initrd, firmware, EFI hook, existing slices and management units matched generation 30. `nixfmt` passed.
  - A native derivation built through the baseline daemon in `/system.slice/nix-daemon.service`, with weight unset. Its object SHA-256 was `052dacb96bcba8088d814ea3069d44d5ef1b7aaaffce19e908a1e9562bab8e6f`.
- [x] [serial] Switch from main through Clan, verify a real Nix build and repeat the contention gate. r[onix.britton-mac-pro.nix-build-weight]
  - `onix-deploy --backend clan` activated generation 31 from `8d9f7d1840` in EFI slot 2. Canonical Cairn validation and all three gates passed. The boot ID, both EFI payload timestamps, generation 30's slot 1 payload, rescue hashes, storage health and policy, pinned SSH, and routes all matched. No new units failed.
  - The live daemon reported systemd and kernel CPU weight 50 with an unlimited CPU quota, the original batch scheduler, and idle I/O. A fresh native Nix build inherited the daemon cgroup and reproduced the baseline object digest.
  - Across four live runs per arm, the matched weight-100 → weight-50 foreground median was 2044 → 1501.5 ms (26.5% less). Compile medians were 9.432 → 9.394 s under overlap and 8.615 → 8.616 s alone. Object and encode digests matched, the transient workloads stopped, and all gates passed.
