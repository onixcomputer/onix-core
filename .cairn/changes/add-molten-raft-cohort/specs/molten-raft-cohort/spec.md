# Molten Raft Cohort Specification Delta

## Purpose

Run Aspen's live Raft cohort `onix-home-lan-3host-v1` in isolated Cloud Hypervisor guests on britton-desktop, aspen1 and aspen3, from one pinned Aspen revision, with keys held as clan vars and the operator's approval key kept off every host.

## ADDED Requirements

### Requirement: The cohort runs the pinned Aspen binding in guests

r[onix.molten_raft_cohort.pin] onix-core MUST take Molten from a `molten` flake input pinned to an exact Aspen commit with no input overrides, and a cohort guest MUST run `molten-startup-source-binding` from that input.

#### Scenario: Guest node daemon uses the pinned binding

r[onix.molten_raft_cohort.pin.binding]
- GIVEN a cohort guest and a committed source-signer public key
- WHEN the guest's NixOS configuration is evaluated
- THEN `services.molten.package` is the pinned input's `molten-startup-source-binding`
- AND `services.molten.sourceTrustFile` names a `molten-node-source-trust-v1` document built from the committed signer public key

### Requirement: Services start only on complete material

r[onix.molten_raft_cohort.readiness] A guest MUST NOT enable the coordination service unless it is a member of `activeCohort`, the pinned Aspen exports `nixosModules.molten-coordination`, and every public key the cohort manifest needs is committed; it MUST NOT enable the node daemon without a committed source-signer public key.

#### Scenario: Missing public keys keep the services off

r[onix.molten_raft_cohort.readiness.pending]
- GIVEN an active member, and a missing cohort public entry or coordination module
- WHEN the guest is evaluated
- THEN `services.molten-coordination` is not enabled
- AND evaluation warns, naming each missing item

#### Scenario: Complete material enables the cohort

r[onix.molten_raft_cohort.readiness.complete]
- GIVEN an active member, and all public entries, the signer key and the coordination module exist
- WHEN the guest is evaluated
- THEN the coordination service is enabled with the generated `cohort.json`, the public `keys.json` and this guest's deployed key paths

### Requirement: A host never embeds an ungenerated guest

r[onix.molten_raft_cohort.guest_vars] A host carrying a `cloud-hypervisor-vm` instance MUST fail to evaluate, naming the guest and each missing vars file, when any clan vars file that guest declares has not been generated.

#### Scenario: Missing guest vars fail only that guest's host

r[onix.molten_raft_cohort.guest_vars.guard]
- GIVEN a guest with a declared vars file missing under `vars/`
- WHEN its host's toplevel is evaluated
- THEN evaluation fails with a message naming the guest, the missing files and `clan vars generate <guest>`
- AND hosts of other guests still evaluate

### Requirement: Guest networks are routed and isolated

r[onix.molten_raft_cohort.network] Each cohort host MUST give its guests a private VM subnet behind its own bridge, MUST route the other hosts' VM subnets via their LAN addresses without NAT, and MUST forward bridge traffic only for UDP 7400/7600 and TCP 7500 between VM subnets, SSH and TCP 7500 from the controller host, and NTP egress.

#### Scenario: Host renders routes and an allow-listed forward filter

r[onix.molten_raft_cohort.network.rules]
- GIVEN britton-desktop, aspen1 or aspen3
- WHEN its configuration is evaluated
- THEN `molten-cohort-routes` routes the two other VM subnets via their hosts' LAN addresses on its LAN interface
- AND the `cloud-hypervisor-forward` table accepts only the listed flows across `br-chv` and drops the rest
- AND the only NAT rule masquerades guest UDP 123 to non-private addresses

#### Scenario: Guest address must match its VM instance

r[onix.molten_raft_cohort.network.assert]
- GIVEN a guest whose policy address is not reserved by its host's `cloud-hypervisor-vm` instance, or lies outside that host's subnet
- WHEN the host is evaluated
- THEN an assertion fails naming the guest

### Requirement: Unbootstrapped guests never fail host activation

r[onix.molten_raft_cohort.vm_unit] A `cloud-hypervisor-vm` unit MUST be skipped, not failed, while its disk image is absent, MUST NOT be restarted by a host switch, and MUST attach a raw image through virtio-blk whose guest flushes reach the host disk.

#### Scenario: Missing image skips the unit

r[onix.molten_raft_cohort.vm_unit.condition]
- GIVEN a host deployed before its guest image is bootstrapped
- WHEN its configuration is evaluated
- THEN the VM unit carries `ConditionPathExists` on the image and `restartIfChanged = false`
- AND its disk argument names `image_type=raw`

### Requirement: The approval key is operator-only and never deployed

r[onix.molten_raft_cohort.approval_key] The `aspen-production-approval-operator-key` and `molten-source-signer-key` clan secrets MUST NOT be deployed to any host and MUST be encrypted only to the operator user's age keys, without changing any machine's default sops groups.

#### Scenario: A host-readable approval secret fails evaluation

r[onix.molten_raft_cohort.approval_key.guard]
- GIVEN the approval or source-signer secret names an age recipient outside `sops/users/brittonr/key.json`, another sops backend, a machine link, a group link, or a user link other than `brittonr`
- WHEN britton-desktop is evaluated
- THEN an assertion fails naming the secret

### Requirement: Cohort hosts do not sleep

r[onix.molten_raft_cohort.suspend] A cohort host with `inhibitSleep` MUST NOT suspend or hibernate.

#### Scenario: Sleep targets are masked

r[onix.molten_raft_cohort.suspend.masked]
- GIVEN aspen3 carries `molten-raft-cohort-host` with `inhibitSleep`
- WHEN its configuration is evaluated
- THEN the sleep, suspend, hibernate, hybrid-sleep and suspend-then-hibernate targets are disabled, and logind ignores lid, suspend-key, hibernate-key and idle triggers
