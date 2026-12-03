## Mac Pro hardware AES for SSH transfers

- [x] [serial] Compare native OpenSSH ciphers without changing the management listener. r[onix.britton-mac-pro.ssh-aes]
  - Four rotated 768 MiB loopback downloads per arm matched the fixture digest and negotiated the intended cipher. Median wall / combined CPU seconds were 1.128 / 1.865 for stock ChaCha20-Poly1305, 0.545 / 0.716 for AES-128-GCM and 0.633 / 0.852 for AES-256-GCM. AES-256-GCM retains the 256-bit key size and exceeded both gates. The temporary listener and keys were removed.
- [x] [serial] Qualify the exact Mac-only generation and verify cipher negotiation, byte parity, and host trust. r[onix.britton-mac-pro.ssh-aes]
  - `w6zprabp` adds one profile command, pointing to the same OpenSSH as generation 48. The remaining profile commands, SSH configs and units, kernel, initrd, firmware, EFI hook, Nix settings, mounts, and resource units matched. Targeted `nixfmt` and the system build passed.
  - Four rotated pairs gave 1,131.939 → 526.494 ms wall and 1.873 → 0.708 s combined CPU. Both directions negotiated AES-256-GCM with the launcher. Full stream digests matched, and strict host-key checking rejected the unknown peer before delivering bytes.
- [ ] [serial] Activate through Clan from main and repeat the proof with the installed command and retained EFI payload. r[onix.britton-mac-pro.ssh-aes]
