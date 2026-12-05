## Mac Pro banked Zstandard streams

- [x] [serial] Measure bank affinity for pack and restore and select the contract. r[onix.britton-mac-pro.zstd-streams]
  - Three rotated trials on 512 MiB incompressible data: pack was 181.4 ms unpinned, 123.3 pinned to bank 0 and 119.0 pinned to bank 1 (CPU 753 → 409 and 406 ms); restore was 155.4, 102.0 and 104.7 ms (CPU 427 → 257 and 270 ms). Archives and restores were byte-identical and sizes unchanged.
  - A paired pack test showed no benefit from splitting two pack jobs across banks (140.3 ms both on one bank versus 138.5 split), because each job already uses eight workers. Keep the selector for coexistence with other banked work. Select default bank 0 with an optional `--bank 1`.
- [x] [serial] Build the exact preset and verify byte identity and bounds. r[onix.britton-mac-pro.zstd-streams]
  - The `fvix0rbh` closure changes only the `mac-pro-zstd` profile command; other profile commands, the kernel, initrd, firmware and boot hook matched generation 118. The generated `/etc/dbus-1` and `/etc/systemd/{system,user}` trigger symlinks are content-addressed per generation and were the only `/etc` differences. Targeted `nixfmt` passed.
  - Six exact rotations on 512 MiB incompressible data: pack was 141.4 ms unpinned, 116.9 default-bank and 116.3 bank 1 (CPU 563 → 380 and 383 ms); restore was 164.0, 106.7 and 102.0 ms (CPU 487 → 261 and 255 ms). Every archive and restore was byte-identical, sizes matched, and invalid bank or missing arguments exited 64.
- [ ] [serial] Switch through Clan and repeat the installed stream checks and rollback. r[onix.britton-mac-pro.zstd-streams]
