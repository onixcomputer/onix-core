## Mac Pro hardware AES for SSH transfers

- [x] [serial] Compare native OpenSSH ciphers without changing the management listener. r[onix.britton-mac-pro.ssh-aes]
  - Four rotated 768 MiB loopback downloads per arm matched the fixture digest and negotiated the intended cipher. Median wall / combined CPU seconds were 1.128 / 1.865 for stock ChaCha20-Poly1305, 0.545 / 0.716 for AES-128-GCM and 0.633 / 0.852 for AES-256-GCM. AES-256-GCM retains the 256-bit key size and exceeded both gates. The temporary listener and keys were removed.
- [x] [serial] Qualify the exact Mac-only generation and verify cipher negotiation, byte parity, and host trust. r[onix.britton-mac-pro.ssh-aes]
  - `w6zprabp` adds one profile command, pointing to the same OpenSSH as generation 48. The remaining profile commands, SSH configs and units, kernel, initrd, firmware, EFI hook, Nix settings, mounts, and resource units matched. Targeted `nixfmt` and the system build passed.
  - Four rotated pairs gave 1,131.939 → 526.494 ms wall and 1.873 → 0.708 s combined CPU. Both directions negotiated AES-256-GCM with the launcher. Full stream digests matched, and strict host-key checking rejected the unknown peer before delivering bytes.
- [x] [serial] Activate through Clan from main and repeat the proof with the installed command and retained EFI payload. r[onix.britton-mac-pro.ssh-aes]
  - Canonical Cairn validation and all three gates passed. `onix-deploy --backend clan` activated generation 49 from `b72c8a3c` in EFI slot 2. Smoke passed, and the boot ID, both EFI payloads, generation 48's slot 1 rollback, rescue assets, storage health, queue settings, and management service invocations were unchanged.
  - Four rotated pairs with the installed launcher gave 1,140.574 → 605.859 ms median wall time and 1.887 → 0.833 s median combined CPU. Both cipher directions, complete digests, and strict unknown-host rejection matched staging. The private listener, runtime directory and keys were removed.
