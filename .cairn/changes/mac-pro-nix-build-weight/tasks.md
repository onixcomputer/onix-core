## Mac Pro build CPU weight

- [x] [serial] Measure weighted build contention without a hard CPU cap. r[onix.britton-mac-pro.nix-build-weight]
  - At weights 100, 50 and 25, foreground encode medians were 2039, 1692 and 1627 ms under the same 24-worker native compilation load. Compile medians were 10007, 10103 and 10005 ms under overlap, and 8899, 8954 and 8927 ms alone. Object and encode digests matched. Weight 50 was the highest passing weight.
- [x] [serial] Build the exact Mac-only generation and compare daemon, boot and management inputs. r[onix.britton-mac-pro.nix-build-weight]
  - The `m31jm68an0n0sffgvs0g8a8h1zh466f0` closure adds exactly `CPUWeight=50` to the daemon drop-in. The rest of that unit, Nix configuration, profile, kernel, initrd, firmware, EFI hook, existing slices and management units matched generation 30. `nixfmt` passed.
  - A native derivation built through the baseline daemon in `/system.slice/nix-daemon.service`, with weight unset. Its object SHA-256 was `052dacb96bcba8088d814ea3069d44d5ef1b7aaaffce19e908a1e9562bab8e6f`.
- [ ] [serial] Switch from main through Clan, verify a real Nix build and repeat the contention gate. r[onix.britton-mac-pro.nix-build-weight]
