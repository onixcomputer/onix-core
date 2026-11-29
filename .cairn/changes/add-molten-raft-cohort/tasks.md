## Phase 1: Implement (slice E)

- [x] [serial] Pin `molten` (Aspen `7d1cbbb9f08895742bd7b82598a4148010e99913`, no follows) and `molten-checker` (OnixOS `05fe8ac8`, NAR hash matching Aspen's campaign pin) as flake inputs. r[onix.molten_raft_cohort.pin]
- [x] [serial] Make `cloud-hypervisor-vm` safe for host deploys: `ConditionPathExists` on the image, `restartIfChanged = false`, `image_type=raw`, a guard naming missing guest vars, and a prebuilt-`TOPLEVEL` bootstrap installed as `cloud-hypervisor-bootstrap`. r[onix.molten_raft_cohort.vm_unit] r[onix.molten_raft_cohort.guest_vars]
- [x] [serial] Rework `cloud-hypervisor-host` for per-host routed subnets, DHCP-only input from guests, a default-drop bridge forward filter with NTP-only NAT. Add `molten-raft-cohort-host` with routes, cohort forward rules, sleep inhibit and host generators. r[onix.molten_raft_cohort.network] r[onix.molten_raft_cohort.suspend]
- [x] [serial] Add the five guest machines, their `cloud-hypervisor-vm` instances and the `molten-raft-cohort` guest tag (node daemon, gated coordination service, `cohort.json`, `keys.json`, source trust, guest generators). r[onix.molten_raft_cohort.pin.binding] r[onix.molten_raft_cohort.readiness]
- [x] [serial] Keep the approval and source-signer keys as clan secrets encrypted to brittonr only (`generate-operator-keys.sh`, eval guard), leaving every machine's default sops groups unchanged. r[onix.molten_raft_cohort.approval_key]
- [x] [serial] Correct aspen3's LAN address and build aspen1 as `brittonr@britton-desktop`; document the cohort, vars generation, bootstrap and deploy order. r[onix.molten_raft_cohort.network.assert]

## Phase 2: Generate, deploy and verify (integration owner)

- [ ] [serial] `clan vars generate` for the five guests, then britton-desktop; run `modules/molten-cohort/generate-operator-keys.sh` (docs/molten-raft-cohort.md, Bring-up step 2); confirm the operator-secret recipients; commit vars, sops and keys before merging. r[onix.molten_raft_cohort.guest_vars] r[onix.molten_raft_cohort.approval_key.guard]
- [ ] [serial] Evaluate the eight toplevels against the generated vars. r[onix.molten_raft_cohort.guest_vars.guard]
- [ ] [serial] Repin `molten` to the code-freeze revision R once Aspen slices A–D land; sign the binding with `molten-source-signer`. r[onix.molten_raft_cohort.pin.binding]
- [ ] [serial] Build all eight systems, deploy the hosts, bootstrap each guest, deploy each guest. r[onix.molten_raft_cohort.vm_unit.condition]
- [ ] [serial] On each host verify the routes, the `cloud-hypervisor-forward` counters, the masked sleep targets, and guest reachability from britton-desktop (SSH, TCP 7500). r[onix.molten_raft_cohort.network.rules] r[onix.molten_raft_cohort.suspend.masked]
- [ ] [serial] On each active guest verify `molten` and `molten-coordination` are active and NTP is synchronised. r[onix.molten_raft_cohort.readiness.complete]

## Verification (2026-11-29, slice E)

All evaluations ran on britton-desktop with `path:` flake refs; nothing was built or deployed and no vars were generated. Fixtures were throwaway copies in `/tmp/mrc/`, with fixture public vars, placeholder secrets and guest sops keys.

- **Worktree, unmodified vars:** each of the eight toplevels fails only on the guests' missing clan vars (`openssh/ssh.id_ed25519.pub`), as expected before `clan vars generate`.
- **Fixture, molten pinned at `7d1cbbb9f`:** all eight `system.build.toplevel.drvPath`s evaluate. The guests warn that coordination waits for `nixosModules.molten-coordination`.
- **Fixture with `--override-input molten path:<aspen-coord-module copy>`:**
  - `molten-vm-a1-1`: `services.molten` and `services.molten-coordination` are enabled with the generated `cohort.json` and `keys.json`. NTP servers are by address. No failed assertions; the toplevel evaluates.
  - `molten-vm-bd2` (outside `production`): node daemon only.
  - aspen1: routes, the `cloud-hypervisor-forward` and `cloud-hypervisor-nat` (NTP-only) tables, and DHCP-only bridge input are in place, with no `networking.nat`. The VM units have `ConditionPathExists` on the image, `restartIfChanged = false` and `image_type=raw`. Sleep targets are masked. The toplevel evaluates.
- **Guest-vars guard:**
  - With `molten-vm-a1-2/openssh` removed, aspen1 fails with `cloud-hypervisor-vm: guest 'molten-vm-a1-2' has no generated clan vars for: …`.
  - aspen3 and britton-desktop still evaluate.
- **Operator-secret guard** (re-run after moving the keys to clan secrets):
  - With fixture `sops/secrets/{aspen-production-approval-operator-key,molten-source-signer-key}` encrypted only to brittonr, britton-desktop has no failed assertions. Its `clan.core.sops.defaultGroups` is still `["admins"]`, and its toplevel evaluates.
  - Adding a `machines/aspen1` link, a `groups/admins` link and aspen1's age recipient fails the assertion, naming each.
- **Forward chains** (read-only `nft` over root SSH on britton-desktop, aspen1 and aspen3): `ip filter FORWARD` has policy accept. DOCKER-FORWARD has no drop, reject or 172.16 rule. ts-forward drops only 100.64.0.0/10 leaving through `tailscale0`.
- **Checks:**
  - `nix fmt` on the changed files: a second run reports 0 changed.
  - `shellcheck modules/cloud-hypervisor-vm/bootstrap.sh`: clean.
  - `nix build path:.#checks.x86_64-linux.tag-registry-sync`: OK.
- **Cairn:**
  - `cairn gate proposal|design|tasks add-molten-raft-cohort`: PASS.
  - `cairn validate`: this change has no errors. `valid:false` comes only from the existing `disable-local-zfs-snapshot-retention`.
