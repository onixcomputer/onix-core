## ADDED Requirements

### Requirement: Borg receivers preserve OpenSSH per-key repository isolation

r[onix.backup.openssh_transport] Every Tailscale-enabled Borg receiver MUST use OpenSSH rather than Tailscale SSH on its existing SSH listener, converge the persisted Tailscale SSH preference to false and reject contradictory SSH-enabling startup flags. General clients MUST use the existing aspen1.clan certificate principal with strict host checking and their existing Borg identity; DNS-alias key drift MUST NOT be bypassed by silently replacing host keys or relaxing trust. Existing repository paths, encryption/SSH keys, forced per-key commands and unrelated peers' SSH policy MUST remain unchanged. A client addressing the relative repository MUST reach only the repository bound to its key, and MUST NOT execute arbitrary commands or select another key's repository. Configuration proof MUST be distinguished from live activation and successful production backups.

#### Scenario: Already-authenticated receiver adopts the repair

- GIVEN the receiver is already logged into Tailscale
- WHEN the repaired generation activates
- THEN tailscale set explicitly disables SSH interception without reauthentication
- AND OpenSSH retains its existing listener and repository-restricted authorized keys

#### Scenario: A client uses its repository key

- GIVEN two keys bound to separate repositories through generated OpenSSH forced commands
- WHEN a client creates and restores an encrypted archive using the relative repository path
- THEN restored bytes match the source
- AND attempts to select the other repository or execute an arbitrary command fail without modifying that repository

#### Scenario: Another module attempts to enable SSH interception

- GIVEN a Borg receiver's Tailscale startup flags include an SSH-enabling flag
- WHEN its configuration is validated
- THEN the contradictory transport policy is rejected before activation

#### Scenario: The production receiver is offline

- GIVEN Aspen1 cannot be reached over the known tailnet/LAN routes or direct mDNS
- WHEN the declarative repair and isolated protocol verification complete
- THEN deployment remains explicitly blocked
- AND no successful live backup, repository reinitialization, pruning or archive repair is claimed

### Requirement: Full deployment plans are read-only and source-bound

r[onix.backup.deployment_review] The requested Aspen1, britton-desktop and Aspen3 deployment plans MUST use one immutable source snapshot and identify each current generation, candidate generation or observed build blocker, GC roots, expected service disruption and unresolved host-identity, secret, ownership or storage prerequisites. Planning MUST NOT activate generations, upload vars, change SSH preferences/trust, restart services, mount or repair storage, start backups or prune archives. Native dry-activation MAY be used only after verifying its custom dry-run fragments are non-mutating.

#### Scenario: Review three candidate generations

- GIVEN the user selected full_plan and withheld activation approval
- WHEN candidate builds and read-only disruption checks finish
- THEN each host has a concrete retained candidate or an evidence-backed blocker
- AND the plan names the dependency order and the exact decisions still requiring approval
- AND current runtime state, backup archives, keys and the SSD recovery hold remain unchanged
