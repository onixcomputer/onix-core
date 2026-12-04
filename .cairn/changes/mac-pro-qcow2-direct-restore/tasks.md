## Mac Pro direct sparse QCOW2 restore

- [x] [serial] Compare synchronized direct and buffered restores on the internal Apple NVMe. r[onix.britton-mac-pro.qcow2-direct-restore]
  - Three rotated system and mixed restores gave 155 → 145 and 338 → 290 ms buffered → direct, with CPU at 0.490 → 0.440 and 0.700 → 0.530 s. The direct outputs retained 16 KiB each rather than 191.97 and 448.03 MiB. Digests, output sizes, allocated blocks and physical write counters matched the contract.
- [x] [serial] Build the exact Mac-only generation and verify byte, extent and residency parity. r[onix.britton-mac-pro.qcow2-direct-restore]
  - Recovered the active generation 83 closure over pinned SSH and matched its NAR hash. The `vbsvvpm0` candidate adds only `/etc/mac-pro-qcow2-direct-restore.opts`. QEMU, system profile, kernel, initrd, EFI hook, firmware and prior `/etc` entries match. Targeted `nixfmt` and the staged NAR check passed.
  - Four staged medians were 167.5 → 134.5 and 406.5 → 308.5 ms, with CPU at 0.570 → 0.435 and 0.750 → 0.565 s. Peak direct RSS was below 28 MiB. Each direct output retained only one 16 KiB page; buffered outputs retained 191.97 and 448.03 MiB. All bytes, 48 and 16 logical data ranges, allocated sizes and physical write checks matched; archives and inputs were unchanged.
- [ ] [serial] Activate through Clan and verify installed sparse restores and the previous EFI payload. r[onix.britton-mac-pro.qcow2-direct-restore]
