## Why

Aspen's live Raft engine needs a real multi-host cohort before its production admission can be evidenced (Aspen change `admit-live-raft-production-cohort`, Phase 3). Operator decision 5 (2026-11-29) fixed the environment on britton-desktop, aspen1 and aspen3, deployed through onix-core and Clan, as `onix-home-lan-3host-v1`. The operator then scoped the voters into isolated Cloud Hypervisor VMs, one per physical host for the production cohort, plus two more for operator-approved five-voter runs, on routed per-host subnets that never sit on the LAN directly; Aspen declares that environment as `onix-home-lan-3vm-v1`, and this cohort uses the same id.

Nothing in onix-core yet pins Aspen, defines the guests, routes their subnets, carries the cohort keys or holds the operator's production-approval key. The `cloud-hypervisor-vm` service has been disabled since it blocked britton-desktop deploys, and aspen3's recorded LAN address is stale.

## What Changes

- Add a `molten` flake input pinned to an exact Aspen commit with no `follows`, and a `molten-checker` input pinning the OnixOS register checker the cohort workload names.
- Add five clan machines, `molten-vm-bd1`, `molten-vm-bd2` (britton-desktop), `molten-vm-a1-1`, `molten-vm-a1-2` (aspen1) and `molten-vm-a3-1` (aspen3), tagged `cloud-hypervisor-guest` and `molten-raft-cohort`, each with a `cloud-hypervisor-vm` instance on its host (2 vCPU, 4 GiB, its own raw image).
- The `molten-raft-cohort` guest tag:
  - sets the disk layout, root SSH and NTP by address;
  - declares the node keys and the shared operator key as clan vars;
  - runs Aspen's node daemon from the pinned binding with a public source-trust selection;
  - runs the coordination service for `activeCohort` members once every public key and the Aspen module exist, from a generated `cohort.json` and `keys.json`.
- Fix the `cloud-hypervisor-vm` service so it cannot block host deploys: skip a guest whose image is absent, never restart a running guest on a host switch, use virtio-blk on a raw image with flushes honoured, and let `bootstrap.sh` install a prebuilt guest system (installed on hosts as `cloud-hypervisor-bootstrap`).
- Rework the `cloud-hypervisor-host` tag for routed, isolated guests: a per-host VM subnet (`inventory/tags/cloud-hypervisor-host.json`), DHCP only from the host, and a forward filter that drops all bridge traffic except allowed rules. The tag itself allows only NTP egress (the only NAT).
- Add a `molten-raft-cohort-host` tag on the three hosts:
  - static routes to the other hosts' VM subnets via their LAN addresses;
  - forward rules for UDP 7400/7600 and TCP 7500 between VM subnets, and SSH and TCP 7500 from britton-desktop;
  - a sleep inhibit;
  - the controller's client key, and an evaluation guard on the operator's two never-deployed keys. Those are clan secrets (`aspen-production-approval-operator-key` and `molten-source-signer-key`), encrypted only to the user brittonr by `modules/molten-cohort/generate-operator-keys.sh`, with their public halves committed under `modules/molten-cohort/keys/`.
- Correct aspen3's `addresses.lan` (192.168.1.229 → 192.168.1.132) in `machines.ncl`, the brittonr SSH profile and the OnixOS known-hosts list. Build aspen1 as `brittonr@britton-desktop`.
- Document the cohort, the bootstrap and the deploy order in `docs/molten-raft-cohort.md`.

## Impact

- **Files**:
  - flake: `flake.nix`, `flake.lock`;
  - tags: `inventory/tags/{molten-raft-cohort,molten-raft-cohort-host,cloud-hypervisor-host}.{nix,json}`;
  - inventory: `inventory/core/{contracts,machines}.ncl`, `inventory/services/services.ncl`;
  - modules: `modules/cloud-hypervisor-vm/{default.nix,bootstrap.sh}`, `modules/molten-cohort/*`;
  - guests: `machines/molten-vm-*/configuration.nix`;
  - other: `inventory/home-profiles/brittonr/base/ssh.ncl`, `onixos/services/sshd.ncl`, `AGENTS.md`, `docs/molten-raft-cohort.md`.
- **Prerequisite to merge**: new clan machines evaluate only after `clan vars generate` has produced their public vars (openssh host key and certificate, state-version). Each host embeds its guests' systems, so the three hosts stop evaluating until their guests' vars are committed.
- **Secret policy**: no machine's `clan.core.sops.defaultGroups` changes. The operator keys bypass Clan vars, so no default group (whose `admins` holds machine aspen1) is added.
- **Host behaviour**:
  - All three hosts gain IP-forwarded VM subnets and stop sleeping.
  - The `cloud-hypervisor-host` bridge is no longer trusted or NAT'd beyond NTP; the disabled chv-dev guests would need their own allow rules.
- **Risk**:
  - Cross-host guest traffic transits the LAN unencrypted at IP level; Molten authenticates every peer and request.
  - The coordination operator key is on every guest (coordination authority, not production approval).
  - Routed guest traffic depends on docker's and Tailscale's forward chains not dropping it. This was checked read-only on 2026-11-29 and is a bring-up preflight.
- **Non-goals**:
  - No `clan vars generate`, signing, bootstrap or deploy in this change.
  - No production policy, environment declaration or approval (Aspen slices A, B and G).
  - No IPv6, Wi-Fi, tailnet or USB4 path.
- **Testing**:
  - Evaluate the eight toplevels (three hosts, five guests) against fixture public vars in a throwaway copy, and against the Aspen coordination module.
  - Exercise the approval-recipient guard with positive and negative fixtures.
  - Run treefmt and `checks.x86_64-linux.tag-registry-sync`.
