## Context

The Mac is `Mac14,8` (2023 Mac Pro, M2 Ultra). The controller reaches its SSH service at `192.168.86.52` through `aspen3-1`. Aspen3 already pins the target's ED25519 host key.

## Decisions

- Declare the Mac in the Nickel inventory and use the shared Nix baseline. Preserve the installed macOS, the existing admin account (`brittonr`, UID 501, GID 20, `/bin/zsh`), and its home directory. No builder keys or new fleet services are granted access.
- Bootstrap multi-user Nix with the upstream checksum-verified Darwin installer. From a WASM-enabled controller, evaluate the flake, copy the exact derivation over SSH, build natively on the Mac, and activate the built closure. Pin both SSH hosts; use `ssh -J aspen3-1 root@192.168.86.52` for access from outside the site.
- Check the active system and profile, the Nix daemon, and key-based SSH after activation. There is no previous Darwin generation to roll back to; the upstream Nix installer retains copies of files it replaces.

## Native NixOS migration

The [Asahi M2 support matrix](https://asahilinux.org/docs/platform/feature-support/m2/#m2-promaxultra-devices) lists the Mac Pro installer as WIP, but the shipped Asahi `v0.9.2` installer admits `j180dap` without expert mode. The official `uefi-only-20261002-asahi-7.1.13-2.zip` contains the `J180d` device tree. Both files were checksum-verified and staged under `~/nixos/`.

The published July NixOS ISO expects legacy firmware under `asahi/`; the current Asahi installer writes `vendorfw/firmware.cpio` instead. Use `nix-community/nixos-apple-silicon` at `b170a074d766c8d0b670c7df763af5b93d0ede09`, which reads the current layout in the initrd.

That revision built `nixos-26.11.20261124.58d0d3e-aarch64-linux.iso` on `spark-e442`. The ISO has a valid UEFI El Torito entry and a FAT EFI boot image. The copy at `~/nixos/nixos-26.11.20261124.58d0d3e-aarch64-linux.iso` on the Mac is 653,637,632 bytes and matches the source SHA-256 `5c73699bd02ee73c320b40d45352ebf67757b10d26bdb112fc0c65b8036e39ff`.

After the operator verified a restorable backup and approved 4 TB, the Asahi installer shrank the macOS APFS store on the internal 8 TB `disk0` to 3,998,552,686,592 bytes. Its partition UUID and the iBoot and system recovery partitions were preserved. Asahi created a separate NixOS stub, 500 MB EFI partition, 2 GiB installer partition, and roughly 3.99 TB Linux root partition. Readback of the internal ISO matched the source SHA-256. No USB drive was used.

Local Recovery approved the NixOS entry. The Asahi Linux kernel found the ISO but its initrd could not mount `/sysroot/iso`: Linux ISO9660 rejects the internal NVMe device's 4 KiB logical sectors. A read-only loop mount presented 512-byte sectors and read the ISO successfully on a disposable 4 KiB NVMe guest. The installer's GRUB menu appends a small initrd archive that points `sysroot-iso.mount` at the installer PARTUUID with `Options=ro,loop`. The original loader config is retained as `EFI/BOOT/grub-stock.cfg`. This change did not rewrite the ISO or resize any partition.

macOS 27.2.1 returned over pinned SSH to its original nix-darwin generation after partitioning and the initial native boot attempt. The repaired live installer then reached wired SSH via Aspen3. Its SSH-only `XDG_SESSION_CLASS=none` override avoided the observed `io.systemd.Login.CreateSession` timeout without disabling PAM account checks or granting password access.

Installation completed on the approved ext4 root (`4e583a4c-4e39-43a7-ae98-0cc848ab3f84`) with systemd-boot on the dedicated ESP (`bf543ab3-cba7-40a6-bde2-15ac314e94d4`). The first package download attempt hit TLS and HTTP/2 errors. Download and installation completed with live-only GSO/GRO limits and one HTTP/1.1 cache connection, without reformatting. The on-disk generation is `/nix/store/5nid8praajdw9fqz3jqmk1yryjlmrxl8-nixos-system-britton-mac-pro-26.11.20261124.58d0d3e`. The previous EFI binary and m1n1 stage 2 are preserved under `/root/install-boot-backup`.

The first installed attempt looped after the Asahi and NixOS logos. macOS returned again over pinned SSH to the original Darwin generation. A read-only ext4 superblock snapshot showed that the installed attempt never mounted the Linux root; the mount count was still one, with `/mnt` from the installer as the last mount. The installed loader entry and initrd both refer to the expected generation and root PARTUUID.

After approving recovery, the operator authorized restoring the previously working Asahi stage 2 and GRUB binary on the NixOS ESP. The GRUB default now boots the same installed kernel and initrd with verbose diagnostics, with a separate internal installer rescue entry. The approved sector update was checked against full pre- and post-image checksums; its rollback bytes are in `/var/root/.onix-esp-repair-1344/nixos-esp-recovery-delta.gz` on macOS. No partition map, macOS, Linux root, or Apple boot policy changed.

The repaired path booted native `aarch64` NixOS with Linux 7.3.4. `/run/booted-system`, `/run/current-system`, and the system profile agreed with the installed generation; `/` was the new ext4 root and `/boot` the dedicated FAT ESP. The Nix daemon socket was active. Pinned SSH through Aspen3 reached `end0` at the expected wired address, though intermittent SSH packet integrity errors remain. The original macOS APFS, iBoot, and recovery partition UUIDs were still present.

The installed NixOS source configuration declares systemd-boot. Do not use its `nixos-rebuild boot` or `switch` for rollback: either can replace the working GRUB and stage-2 files.

## Clan updates

- Make Clan target only `nixosConfigurations.britton-mac-pro`. Keep the deployed macOS generation as an independent rollback OS; do not change its files, partitions, or boot policy.
- Evaluate and build on the controller (`deploy.buildHost = "localhost"`) so the Mac does not need a WASM-capable Nix evaluator, GitHub credentials, or a shared builder key. Keep the Asahi kernel package set on the upstream pin used for the verified boot. Use the fleet nixpkgs for userspace.
- The Mac does not join fleet-wide NixOS service roles. It retains DHCP, its installed Nix package cohort and ED25519 host key, and the single restricted operator key. Clan generates no password, deployment secret, or new SSH identity for it.
- Use the verified ext4 root and dedicated FAT ESP by PARTUUID. An external boot hook checks the machine, both mounts, and the m1n1 and GRUB hashes before staging anything. It writes the candidate kernel and initrd to the inactive slot, then publishes `grub.cfg` on the same ESP. It does not install a bootloader, update EFI variables, or edit the installer or vendor firmware. The original boot menu and its NixOS closure remain available for recovery.
- Prove the exact build and boot hook before `clan machines update britton-mac-pro`. Verify the running system, system profile, and GRUB entry independently, plus a fresh pinned SSH session and Nix store access. A live switch does not by itself prove a new cold boot.

From a controller on the Mac's LAN, run `clan machines update britton-mac-pro --host-key-check strict` with the native Linux host key already pinned. Off-LAN, use the verified Aspen3 jump route with `--target-host`; keep a distinct host-key alias for native NixOS so the same address cannot silently select macOS. Clan's normal `boot` and `switch` actions both use the external hook. To recover at the GRUB console, choose **Original NixOS and internal installer (rescue)**; do not activate the original generation with its old systemd-boot hook.

### First rollout attempt

Clan found the native machine and accepted the frozen flake. It then exited 255 with `Bad packet length` on the pinned SSH connection through Aspen3, during the initial secret-upload connection and before closure transfer, profile update, or boot registration. Separate SSH probes reproduced packet integrity errors with IPv4 and IPv6, and after limiting GSO/GRO. The built generation remains rooted on the controller. Resume with a stable pinned SSH path to the native system; do not weaken host-key or packet integrity checks or force a switch.

On the next trial, a direct TCP read from Aspen3 received a malformed server identification before SSH encryption. A reversible checksum-offload change gave eight clean identifications, but the authenticated transfer timed out. No alternate wired path was available at that point, so the update stayed staged.

The operator moved the same cable to the second built-in Ethernet port. The pinned Mac answered on `end1` at `192.168.86.114`; the active, booted, and profile generations still matched the original install, and the GRUB menu, loader binaries, vendor firmware, and installer menu matched their verified hashes. The second port also corrupted authenticated transfers, so the inventory address was not changed and Clan was not retried over it.

The signed Wi-Fi utility was installed for a temporary wireless test. The enabled `brcmfmac` radio was not rfkill-blocked, but scan results contained zero access points and no address appeared, even after a directed scan and resetting the unused interface. No wireless credential was saved in the repository. The transient service used a root-only file in `/run`, with cleanup on service stop and a runtime limit.

### USB Ethernet rollout

The USB Ethernet adapter (`r8152`, `enu1u4`) obtained `192.168.86.43`. Pinned SSH proved the USB return route and passed authenticated 8 MiB transfers in both directions. `clan machines update britton-mac-pro` then copied the retained closure, set `system-2-link`, registered the new NixOS GRUB entry in slot 1, and completed the live switch without bypassing any checks.

A fresh pinned SSH session verified the active generation and profile, the exact kernel and initrd bytes in the default GRUB entry, and the preserved rescue menu and old closure. The Asahi stage-2 and GRUB binaries, vendor firmware, installer menu, and existing macOS partition identities were unchanged. The generated menu passed `grub-script-check`, Nix store access and key-only SSH worked through USB Ethernet, and the temporary Wi-Fi service and credential file were removed. No reboot was required for the switch; the new entry is registered but has not yet been cold-booted.

### Tailscale peer

Enable the stock NixOS Tailscale daemon on the Mac Pro only. Join the operator's existing tailnet with one interactive login over the verified USB management path. Do not attach the fleet's shared enrollment key, advertise routes, accept remote routes or DNS, or replace key-only OpenSSH with Tailscale SSH.

After pinned OpenSSH was verified over the tailnet, make `root@100.106.23.67` the normal Clan endpoint. The typed inventory accepts `user@host`; use `--host-key-check strict` with `clan ssh britton-mac-pro` and `clan machines update britton-mac-pro`, without supplying a target override. The controller's `~/.ssh/known_hosts` contains the previously verified native ED25519 key for the tailnet address and MagicDNS name. Other controllers must provision the same verified key before connecting (fingerprint `SHA256:9lZyRqAR/6+4sc6BeejdK9YshA5fDCkRaN6YMjAnELY`). `addresses.lan` stays `192.168.86.43` for an explicit USB connection when a LAN jump is available.
