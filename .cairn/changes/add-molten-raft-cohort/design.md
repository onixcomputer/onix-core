## Context

Aspen's production-cohort plan (slice E) leaves the onix-core side to this change. Operator decision 5 fixed the physical environment, and the operator later placed the voters in Cloud Hypervisor VMs:

| Host | LAN | VM subnet | Guests |
| --- | --- | --- | --- |
| britton-desktop | 192.168.1.252 `enp13s0` | 172.16.0.0/24 | `molten-vm-bd1` .21, `molten-vm-bd2` .22 |
| aspen1 | 192.168.1.239 `enp191s0` | 172.16.1.0/24 | `molten-vm-a1-1` .21, `molten-vm-a1-2` .22 |
| aspen3 | 192.168.1.132 `eth0` | 172.16.2.0/24 | `molten-vm-a3-1` .21 |

- **Cohorts.** The production cohort is bd1, a1-1 and a3-1. All five guests form the five-voter cohort.
- **Aspen side.** Aspen's `molten.live-cohort.v1` lowering (`src/reliability/service/recipe/cohort.rs`) binds every grant to exact `IP:port` sockets, caps grants at 24 h, and reads public keys from an `onixos.live-public-keys.v1` manifest. The node daemon module needs a package, a node id and a `molten-node-source-trust-v1` selection. The coordination module (Aspen slice C) is not yet exported at the pinned revision.
- **Existing VM support.** onix-core's `cloud-hypervisor-vm` service and its host and guest tags existed but were disabled in 67223eac. A host's closure embeds each guest system, and guest builds inside britton-desktop deploys hung on stale Nix locks. An unbootstrapped image also failed its unit at activation.
- **Host stacks.** All three hosts run NetworkManager, nftables and docker.

## Decisions

### 1. Flake input, not onixpkgs

**Choice:** `molten.url = "git+ssh://git@github.com/brittonr/aspen.git?rev=<R>"` with no `follows`. Guests consume `packages.<system>.molten-startup-source-binding` and the NixOS modules directly.

**Rationale:** The evidence measures one binding store path. A nixpkgs `follows`, or an onixpkgs re-derivation, builds a different path and loses the source-trust selection.

### 2. Guests as clan machines on routed per-host subnets

**Choice:**

- Each guest is a clan machine with its own vars and is deployed with `clan machines update`.
- Each host's `br-chv` owns `<prefix>.1/24`, and dnsmasq hands out reserved addresses.
- `molten-cohort-routes` (plus a NetworkManager dispatcher hook) routes the other hosts' subnets via their LAN addresses.

**Rationale:** Real hosts and real LAN paths, while voters never hold LAN addresses. Without NAT between subnets, grants bind the guests' real sockets and peers see real addresses.

**Rejected:**
- Bridging guests onto the LAN: exposes them and puts them on DHCP drift.
- NAT between hosts: it rewrites the peer addresses that grants bind.

### 3. Isolation by default, allow lists per tag

**Choice:**

- The host tag drops every new forwarded flow that touches `br-chv` unless an allow rule admits it. Its chain policy is `accept` for flows that never touch the bridge, so docker's own chains keep governing docker traffic.
- The base tag admits only NTP egress, the only NAT.
- `molten-raft-cohort-host` adds the cohort ports between VM subnets, plus SSH and TCP 7500 from britton-desktop.
- The bridge is not trusted on input; guests get DHCP only.

**Rationale:** The operator's rule is routed and isolated. A drop policy on the forward hook would break docker forwarding.

### 4. VM service cannot block host deploys

**Choice:**

- The VM unit carries `ConditionPathExists=<image>`, so an absent image skips the unit rather than failing it.
- `restartIfChanged = false`, so host switches leave running guests alone.
- The disk is `image_type=raw`. Cloud Hypervisor advertises `VIRTIO_BLK_F_FLUSH` and fsyncs on flush.
- `bootstrap.sh` accepts a prebuilt `TOPLEVEL` and ships as `cloud-hypervisor-bootstrap` with its tools, because root on aspen1 and aspen3 cannot fetch the private inputs.
- Before touching a guest's system, the instance checks that every vars file the guest declares exists under `vars/`. If one is missing it throws, naming the guest, the files and `clan vars generate <guest>`, so only that guest's host fails, and with that message rather than Clan's error from deep inside the guest. The chv-dev guests had their vars, so this was not the March failure; it is the failure new guests hit before `clan vars generate`.
- The documented order builds all eight systems first, then deploys the hosts, bootstraps the guests and deploys the guests.

**Rationale:** These address the two recorded failure modes, activation failure and in-deploy guest builds, without changing how guests boot.

### 5. One policy file, readiness by committed material

**Choice:**

- `inventory/tags/molten-raft-cohort.json` holds guests, cohorts and `activeCohort`, ports, workload, tick, grant timing, NTP servers and per-host sleep policy.
- `inventory/tags/cloud-hypervisor-host.json` holds per-host subnets and LAN facts.
- The host tag asserts that each local guest has a VM unit and a dnsmasq reservation for its policy address inside the host subnet.
- A guest runs the node daemon once the source-signer public key is committed. It runs the coordination service only when it is an active member, the Aspen module exists, and every public entry is committed.

**Rationale:** All members must lower identical documents. Fail closed: nothing starts on partial keys.

### 6. Build-time cohort and trust documents

**Choice:** `cohort.json` and `source-gate-trust.json` are `runCommand` outputs built with jq, b3sum and Aspen's pinned nickel. The workload is `campaign.ncl`'s `.register`, or `.snapshot_catch_up` when selected.

**Rationale:** The workload identities and refs hash the binding and the checker. Reading them at evaluation time would be import-from-derivation.

### 7. Raw Ed25519 seeds from clan vars

**Choice:**

- Cohort keys and the approval key are 32-byte seeds stored as JSON byte arrays (`modules/molten-cohort/ed25519-key.py`).
- Public entries are `{bytes, hex}`; the approval key also publishes `public-key-hex`.
- The source signer uses Nix's signing-key format.

**Rationale:** These are the forms Aspen reads (`deploying.rs`, `published.rs`, `operators.ncl`).

### 8. Operator-only recipients for never-deployed keys

**Choice:**

- The approval key and the source signer are clan secrets (`sops/secrets/aspen-production-approval-operator-key`, `sops/secrets/molten-source-signer-key`), not vars.
- `modules/molten-cohort/generate-operator-keys.sh` pipes each secret into `clan secrets set <name> --user brittonr`, so it asks nothing. It commits the public halves under `modules/molten-cohort/keys/`.
- An evaluation assertion on britton-desktop rejects any recipient outside brittonr's age keys, any other sops backend, and any machine, group or other user link.

**Rationale:** Clan vars always add the generator machine's `defaultGroups`, and britton-desktop's `admins` contains machine aspen1. `clan secrets set` adds only the invoking admin and the listed users.

**Rejected:**
- Narrowing britton-desktop's `defaultGroups`: it would quietly change the recipients of every future britton-desktop secret.
- Hand-editing var recipients: Clan's health check would fail every britton-desktop generation.
- Changing `admins`: that is fleet-wide.

### 9. Hosts do not sleep

**Choice:** On hosts with `inhibitSleep` (all three), mask the sleep targets, and force logind's lid, key and idle actions to `ignore`.

**Rationale:** A sleeping host pauses its voters, a crash-stop outside the failure model. aspen3 is a laptop.

## Risks

- **Vars before merge.** New machines, and the hosts that embed them, do not evaluate until the guests' vars exist.
- **Repin.** R must be repinned after Aspen slices A–D land. Until then the coordination service stays off.
- **Forward chains.** Routed guest traffic must pass docker's and Tailscale's `ip filter FORWARD` chains. On 2026-11-29 all three hosts had policy `accept`, an empty DOCKER-USER, no drop in DOCKER-FORWARD, and ts-forward dropping only 100.64.0.0/10 to `tailscale0`. The bring-up preflight re-checks this.
- **VM restarts.** A VM restart boots the host-pinned kernel and toplevel, so deploy hosts and guests from one revision.
- **aspen3's NIC name.** aspen3's `eth0` is a USB dongle. Another NIC can take the name, and the routes and NTP NAT then miss.
- **Renewal restarts.** Renewal restarts the coordination service at 00:00 and 12:00.

## Verification Plan

- In a throwaway copy with fixture public vars:
  - evaluate the eight toplevel `drvPath`s;
  - evaluate the ready path against the Aspen coordination module (services, routes, forward rules, masked sleep targets, generated documents).
- Evaluate britton-desktop's assertions with fixture approval secrets:
  - an operator-only secret passes;
  - a machine link, an `admins` group link or a foreign age recipient fails.
- In the worktree, confirm that evaluation fails only on the missing guest vars.
- Run treefmt on the changed files and `checks.x86_64-linux.tag-registry-sync`.
