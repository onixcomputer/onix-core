## ADDED Requirements

### Requirement: Offer opt-in hardware AES for SSH transfers

r[onix.britton-mac-pro.ssh-aes] The Mac Pro MUST provide `mac-pro-ssh-aes`, an OpenSSH client launcher that selects AES-256-GCM for new connections without changing stock client defaults, host-key checking, authentication, or server and management policy.

#### Scenario: Transfer on a new encrypted connection

- **GIVEN** a trusted SSH peer that supports AES-256-GCM
- **WHEN** the operator starts a fresh connection with `mac-pro-ssh-aes`
- **THEN** the transfer negotiates AES-256-GCM and returns the original bytes

#### Scenario: Preserve the host trust check

- **GIVEN** a peer not in the selected known-hosts files and strict checking enabled
- **WHEN** the operator connects with the launcher
- **THEN** OpenSSH rejects the peer before delivering any payload
