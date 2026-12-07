## ADDED Requirements

### Requirement: Mac Pro keeps a managed macOS rollback

r[onix.britton-mac-pro.darwin] Enrollment MUST preserve the deployed Darwin generation and the existing macOS administrator's UID, GID, and shell when Clan starts targeting native NixOS.

#### Scenario: First activation on the existing OS

- **GIVEN** the Mac Pro still runs its existing macOS installation
- **WHEN** the built Darwin closure is activated on `Mac14,8`
- **THEN** the system profile and `/run/current-system` point to that closure and the Nix daemon responds
- **AND** `brittonr` still has UID 501, GID 20, and `/bin/zsh`

### Requirement: Deployment uses scoped key authentication

r[onix.britton-mac-pro.access] The Mac MUST accept the existing fleet operator key for management but MUST NOT grant access to shared build-farm keys or accept SSH passwords.

#### Scenario: Reconnect from the fleet controller

- **GIVEN** the Mac Pro's Darwin generation is active
- **WHEN** the controller connects through Aspen3 with the pinned Mac host key and the fleet operator key
- **THEN** a fresh root SSH connection reaches the active Darwin generation
- **AND** SSH password and keyboard-interactive authentication are disabled

### Requirement: Clan updates preserve the native boot chain

r[onix.britton-mac-pro.clan-update] `clan machines update britton-mac-pro` MUST build and activate an `aarch64-linux` generation. It MUST register that generation on the verified NixOS ESP without changing the m1n1 binary, GRUB binary, vendor firmware, installer, or Apple boot policy. The original known-good NixOS entry and installer rescue MUST remain selectable.

#### Scenario: Update the Mac Pro from the controller

- **GIVEN** the Mac Pro is booted from its verified ext4 root and GRUB ESP
- **WHEN** the controller runs `clan machines update britton-mac-pro` over pinned SSH
- **THEN** the system profile, live generation, and default GRUB entry select the built closure
- **AND** both loader binaries are unchanged and a fresh key-only SSH session reaches the new generation

### Requirement: Mac Pro joins the existing tailnet as an ordinary peer

r[onix.britton-mac-pro.tailnet] The native system MUST persist a Tailscale client and support operator-approved enrollment without a shared fleet auth key. The Mac MUST NOT act as a subnet router, exit node, or Tailscale SSH server.

#### Scenario: Reconnect through the tailnet

- **GIVEN** the operator has authorized the Mac Pro in the existing tailnet
- **WHEN** the controller connects to its Tailscale address using the verified Linux host key
- **THEN** the same key-only OpenSSH policy reaches the active native generation
- **AND** the USB Ethernet fallback stays available

### Requirement: Clan manages the Mac Pro over pinned Tailscale OpenSSH

r[onix.britton-mac-pro.tailnet-management] Clan MUST use the Mac Pro's Tailscale address by default. Operators MUST use strict SSH host-key verification with the verified native OpenSSH key. The USB LAN address remains an explicit fallback, not an automatic redirect.

#### Scenario: Connect without a target override

- **GIVEN** the operator's controller trusts the verified native OpenSSH host key and both hosts are on the tailnet
- **WHEN** the controller runs `clan ssh britton-mac-pro --host-key-check strict` without a target override
- **THEN** a key-authenticated session reaches the active system at the Tailscale address

#### Scenario: An unpinned controller tries to connect

- **GIVEN** the controller has no trusted host key for the configured Tailscale address
- **WHEN** the controller opens a strict Clan SSH connection without a target override
- **THEN** SSH rejects the host key instead of trusting it on first use
