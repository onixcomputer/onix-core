# Molten raft cohort (`onix-home-lan-3vm-v1`)

Aspen's live Raft cohort (Molten codename) runs in isolated Cloud Hypervisor
VMs on britton-desktop, aspen1 and aspen3, never on the bare hosts. Each host
runs its guests on its own routed VM subnet; the hosts route those subnets to
each other over the home LAN and forward only the cohort's traffic.

The onix-core side is:

- the pinned Aspen and checker flake inputs;
- five guest machines (`molten-vm-*`) with the `cloud-hypervisor-guest` and
  `molten-raft-cohort` tags;
- `cloud-hypervisor-vm` instances and the `cloud-hypervisor-host` and
  `molten-raft-cohort-host` tags on the three hosts;
- the clan vars for every key.

Production admission itself (a committed environment policy and its environment
declaration; the operator dropped the signed approval on 2026-12-02) is a later
step. Until it lands, every Molten service runs in denial mode.

## Topology

| Host | LAN address | LAN interface | VM subnet | Guests |
| --- | --- | --- | --- | --- |
| britton-desktop | 192.168.1.252 | `enp13s0` | 172.16.0.0/24 | `molten-vm-bd1` .21, `molten-vm-bd2` .22 |
| aspen1 | 192.168.1.239 | `enp191s0` | 172.16.1.0/24 | `molten-vm-a1-1` .21, `molten-vm-a1-2` .22 |
| aspen3 | 192.168.1.132 | `eth0` (wired only) | 172.16.2.0/24 | `molten-vm-a3-1` .21 |

- **Cohorts** (`inventory/tags/molten-raft-cohort.json`):
  - `production`: `molten-vm-bd1`, `molten-vm-a1-1` and `molten-vm-a3-1`, one voter per physical host.
  - `five`: all five guests, for the operator-approved five-voter runs.

  `activeCohort` selects the one the coordination service is lowered for. The
  five-voter selection also needs an Aspen revision whose `molten.live-cohort.v1`
  admits five members.
- **Guests:** 2 vCPU, 4 GiB RAM, a 40 GiB raw image at
  `/var/lib/cloud-hypervisor/<guest>.img`, direct kernel boot, virtio-blk and
  virtio-net. Cloud Hypervisor advertises `VIRTIO_BLK_F_FLUSH` and fsyncs the
  image on every guest flush, and the guest's ext4 keeps its write barriers, so
  a guest fsync reaches the host disk. The host dataset under
  `/var/lib/cloud-hypervisor` must not run with `sync=disabled`.
- **Controller:** the campaign controller runs on the britton-desktop host. It
  holds `client.key` and reaches every guest over the routes.
- **Host addresses:** the routes name the hosts' LAN addresses, and every host
  leases its address from DHCP, so the router must reserve .252, .239 and .132.
  aspen3's `eth0` is a USB dongle; its `wlan0` is not part of the path.

## Networking

Policy lives in `inventory/tags/cloud-hypervisor-host.json` (per-host subnet
prefix, LAN address and interface) and `inventory/tags/molten-raft-cohort.json`
(guests, cohorts, ports, NTP servers).

The `cloud-hypervisor-host` tag gives each host:

- a `br-chv` bridge owning `<prefix>.1/24`, with every guest TAP attached;
- dnsmasq, DHCP only, with no DNS server option;
- IP forwarding.

Guests reach no host service but DHCP: the bridge is not a trusted interface.

The tag also adds an `inet cloud-hypervisor-forward` table. Its forward chain
leaves traffic that never touches `br-chv` alone (docker's chains keep
deciding that traffic). For traffic that does touch the bridge, it accepts
established traffic, then the allow rules, and drops everything else. The tag
itself allows only guest NTP (UDP 123) to non-private addresses, and the
`cloud-hypervisor-nat` table masquerades that NTP egress and nothing else.

The `molten-raft-cohort-host` tag adds:

- **Routes:** `ip route replace <other subnet> via <other host's LAN address>
  dev <LAN iface>` for both other hosts. They are applied by
  `molten-cohort-routes.service` and re-applied by a NetworkManager dispatcher
  script whenever the LAN interface comes up or renews its lease. There is no
  NAT between VM subnets; each guest sees its peers' real addresses.
- **Forward rules** (`onix.cloudHypervisorHost.forwardRules`):

  ```
  ip saddr { 172.16.0.0/24, 172.16.1.0/24, 172.16.2.0/24 } ip daddr { … } udp dport { 7400, 7600 } accept
  ip saddr { … } ip daddr { … } tcp dport 7500 accept
  ip saddr 192.168.1.252 ip daddr { … } tcp dport { 22, 7500 } accept
  ip saddr { … } ip daddr { … } icmp type echo-request accept
  ```

Nothing is exposed on the tailnet or WAN. There is no DNS egress, so guests
name their NTP servers by address (`ntpServers`, Cloudflare's
162.159.200.1 and 162.159.200.123).

Each guest's own firewall admits UDP 7400/7600 from the VM subnets, TCP 7500
from the VM subnets and the controller, and SSH.

Partition faults belong inside the guests (an `inet molten-fault` table over
root SSH) or in a separate host table, never in the NixOS tables. Do not
deploy mid-campaign: an nftables reload replaces the NixOS tables.

## Inputs

- `inputs.molten` is `git+ssh://git@github.com/brittonr/aspen.git?rev=<R>`,
  with **no** `follows`: a nixpkgs override would rebuild the binding into a
  different store path from the one the cohort evidence measured. R must be the
  exact Aspen commit the evidence campaigns run. To repin, edit the `rev` in
  `flake.nix` and run `nix flake lock`.
- Guests run `inputs.molten.packages.<system>.molten-startup-source-binding`,
  the runtime binding (`molten-node-source-binding-v2`: the node binary and
  its runtime closure, 356 MiB at R2), and import
  `inputs.molten.nixosModules.molten`. They import
  `nixosModules.molten-coordination` only when the pinned revision exports it.
  The build attestation (`molten-startup-source-attestation`, whose closure is
  the whole 84 GB build) never reaches a guest or a host; it stays on the
  build host.
- `inputs.molten-checker` pins OnixOS at the revision Aspen's
  `scripts/live-reliability-campaign.sh` pins (NAR hash
  `sha256-IOMusYC4xnBCtePYR6ybLiT0BWnAfUKsKL7+eSeeAnM=`). Its
  `semantic-history-contract` binary is the register model the workload names.

Guests, aspen1 and aspen3 build as `brittonr@britton-desktop`, because root on
the desktop has no GitHub key for the private inputs.

## What runs in a guest

| Piece | When |
| --- | --- |
| root SSH, timesyncd, zram, disk layout | always |
| `services.molten` (node daemon) | once the source-signer `key.pub` is committed |
| `services.molten-coordination` | the guest is in `activeCohort`, the module exists at the pin, and every public key the cohort needs is committed |

Until a prerequisite exists, its services stay off and evaluation prints a
warning naming what is missing. Nothing runs on partial key material or an
unsigned trust selection.

Aspen R3 paces the node daemon itself. At R2 its `molten-bounded-loop` reran
`node serve --max-ticks 3600` back to back, about 1,400 ticks a second with a
heartbeat receipt per tick (19-34 MB/s of disk writes per guest, measured on
2026-11-30), and the guest tag replaced `ExecStart` with a paced copy. From R3
the module waits `tickIntervalMs` (default 5 s) between idle ticks, orders
`molten.service` after `nix-daemon`, and ends the loop at its stop marker, so
the tag keeps Aspen's unit unchanged. It sets `uncleanRestart = "classify"`: a
run interrupted by power loss or SIGKILL is classified at the next start and
restarts on its own only when no control request is pending, no job is open
and every started adapter has an established crash class; otherwise the start
is denied with a receipt and recovery stays an operator step.

The cohort runs Aspen R6 (`249e20fe`). R4 fixed the defects that R3's campaigns
exposed on these guests (`evidence/…/runs-r3/NOTES.md`), R5 the one that R4's
power-loss run exposed (`evidence/…/runs-r4/NOTES.md`), and R6 the two that
R5's majority-stop and snapshot catch-up runs exposed
(`evidence/…/runs-r5/NOTES.md`). None of the fixes changes the module's
options, so the tag is unchanged from R3:

- A serve run denied before its first tick now waits one tick interval before
  the loop reruns it.
- `reliability service stop` publishes its request atomically, and the host
  tolerates a torn read.
- The node repairs a ledger member that a power cut left zero-length or
  truncated. At R3 every serve run exited when it reached such a member, and
  that loop restarted molten-vm-bd1's coordination every two minutes after the
  power-loss run.
- The live evidence importer accepts every profile that admission accepts.
- A stopped peer costs a live Raft send round at most a quarter of the
  transport timeout.
- (R5) Every record a later start, serve run or `node status` reads is written
  through a synchronized stage and rename. At R4, a power cut 35 s after
  molten-vm-bd1's node start left its lock records empty, and every later start
  was denied until an operator moved the node root aside.
- (R6) A leader that no quorum has answered for an election timeout refuses
  client writes and reads at once, as a retryable failure, and keeps its term,
  so returning members rejoin it. At R5 the leader survived the majority stop,
  each write waited out the 10 s request deadline, and the pending reads kept
  every member from becoming ready after the others returned.
- (R6) The snapshot catch-up campaign's restart declares a heal deadline that
  covers its outage (up to one hour), so its evidence can import. The selection
  now carries the catch-up mark on the restart fault, so re-export the
  selections whenever the pin moves past R5.

### `cohort.json`

`modules/molten-cohort/cohort.nix` builds the `molten.live-cohort.v1` document
at build time (no import-from-derivation):

- `members`: each member's name, `node:<guest>` node id, and its public, peer
  and client-bind sockets on its guest address, in cohort order;
- `source_binding_ref`: the BLAKE3 of the binding's `binding.json`;
- `workload`: the profile Aspen's `config/live-reliability/campaign.ncl`
  exports for the members' public endpoints. Its identities are the binding
  executable as generator and adapter, the checker binary as model, and the
  fixed client outcome document;
- `run_id`, `extension_id`, `tick_ms` and `grant_lifetime_ms`: from the policy.

Every node refuses requests whose profile differs from the signed workload, so
the workload selects which campaign plan can run. To switch it, set
`"workload": "snapshot_catch_up"` (for the snapshot catch-up class) or
`"register"`, redeploy every active guest, and renew the grants.

### `keys.json` and source trust

`publicKeysFile` is the `onixos.live-public-keys.v1` manifest. It is built from
the committed public vars:

- `shared.operator.key`;
- `shared.client.key`;
- `nodes.<member>.{probe.key,transport.key}`.

`modules/molten-cohort/source-trust.nix` writes the `molten-node-source-trust-v1`
selection. It names:

- the verifier `nix`, from Aspen's own nixpkgs;
- the binding output;
- the committed `modules/molten-cohort/keys/molten-source-signer.pub`;
- the binding, policy and profile refs.

It generates no key, and the file is public.

## Keys

Cohort keys are clan vars:

| Generator | Machine | Files | Deployed |
| --- | --- | --- | --- |
| `molten-cohort-node` | each guest | `probe.key`, `transport.key` (secret); `probe.entry.json`, `transport.entry.json` (public) | to that guest |
| `molten-cohort-operator` | shared by the guests | `operator.key` (secret); `operator.entry.json` (public) | to every guest |
| `molten-cohort-client` | britton-desktop | `client.key` (secret); `client.entry.json` (public) | to britton-desktop |

The operator's key is a clan **secret**, never deployed:

| Secret | Contents | Public half (committed) |
| --- | --- | --- |
| `sops/secrets/molten-source-signer-key` | Nix signing key | `modules/molten-cohort/keys/molten-source-signer.pub` |

- **Key format:** cohort keys are raw 32-byte Ed25519 seeds stored as JSON byte
  arrays, the form `molten reliability live-authority` reads. Public entries are
  `{"bytes": [...], "hex": "..."}`. `modules/molten-cohort/ed25519-key.py`
  generates them.
- **On the guest:** secrets stay root 0400. Aspen's `molten-cohort-keys.service`
  copies them into `/run/molten-cohort/keys` for the `molten` user.
- **Operator key custody:** the coordination `operator.key` is on every guest,
  as in OnixOS, because each node signs its own grant. During a campaign the
  controller also holds a RAM copy, to sign its client grants (see
  [Campaigns](#campaigns)). This is coordination authority; production
  admission rests on the committed policy alone.
- **Source signer:** distinct from britton-desktop's `nix-signing-key`, so
  nothing else the workstation builds can satisfy Molten's source trust.

### Who can decrypt the operator's key

A clan vars secret is always encrypted to its machine's
`clan.core.sops.defaultGroups`. For britton-desktop that is `admins`, which
also holds machine aspen1, a cohort host. Clan has no per-generator recipient
option, so the operator's key is not a var.

`modules/molten-cohort/generate-operator-keys.sh` creates it with
`clan secrets set <name> --user brittonr`. That encrypts the secret to the
invoking admin and to `--user brittonr` only: no machine, and no group. No
machine's default groups change. The script pipes the secret in, so it asks
nothing, and it refuses to replace an existing key.

An evaluation guard on the controller, britton-desktop
(`modules/molten-cohort/host-generators.nix`), enforces the rule. Once the secret
exists, britton-desktop fails to evaluate unless its sops file:

- names only the operator's age keys (`sops/users/brittonr/key.json`);
- uses no other sops backend;
- has no machine link, no group link and no user link but `brittonr`.

To inspect it by hand:

```sh
d=sops/secrets/molten-source-signer-key
jq -r '.sops.age[].recipient' "$d/secret"     # ⊆ jq -r '.[].publickey' sops/users/brittonr/key.json
ls "$d"                                       # secret users (no machines, no groups)
```

## Bring-up

Generation, signing and deploys belong to the integration owner; agents do not
run them. Run everything as brittonr on britton-desktop from one onix-core
checkout, and deploy hosts and guests from the same revision: a host pins its
guests' kernel, initrd and toplevel. Hosts embed the onix-core revision
(`system.configurationRevision`); guests do not (`cloud-hypervisor-guest`
forces it to null), because `clan machines update <guest>` evaluates without
the revision and the host must pin the same toplevel clan deploys. A docs-only
commit therefore changes the hosts but no guest.

1. **Router and forwarding preflight.** Reserve 192.168.1.252, .239 and .132
   for the three hosts. On each host, confirm that docker's and Tailscale's
   forward chains cannot drop routed 172.16.x traffic. The `ip filter FORWARD`
   policy must be `accept`, and neither chain may hold a drop or reject that
   could match it:

   ```sh
   for h in root@britton-desktop.clan root@aspen1.local root@aspen3-1; do
     ssh "$h" 'nft list chain ip filter FORWARD | grep policy;
       nft list chain ip filter DOCKER-FORWARD | grep -E "drop|reject|172\.16" || echo "DOCKER-FORWARD: no drop";
       nft list chain ip filter ts-forward | grep -E "drop|reject"'
   done
   # expected: "policy accept", "DOCKER-FORWARD: no drop", and only
   # `ip saddr 100.64.0.0/10 oifname "tailscale0" … drop` in ts-forward
   ```

   On 2026-11-29 all three hosts matched. DOCKER-USER was empty and
   DOCKER-FORWARD had no drop or reject, and ts-forward drops only
   100.64.0.0/10 traffic leaving through `tailscale0`.

2. **Generate vars before anything lands on main.** New clan machines
   evaluate only once their public vars exist: Clan's sshd service reads the
   openssh host key, its certificate and `state-version`. Each host embeds its
   guests' systems, so a host whose guest lacks vars fails to evaluate. The
   `cloud-hypervisor-vm` module names that guest and each missing file
   instead of failing deep inside the guest. Other hosts are unaffected.

   Run this as brittonr on britton-desktop, with the operator's age key
   available to sops, in this order:

   ```sh
   export NIX_CONFIG=$'min-free = 0\nmax-free = 0'
   nix develop --accept-flake-config .#minimal -c clan vars generate molten-vm-bd1
   nix develop --accept-flake-config .#minimal -c clan vars generate molten-vm-bd2
   nix develop --accept-flake-config .#minimal -c clan vars generate molten-vm-a1-1
   nix develop --accept-flake-config .#minimal -c clan vars generate molten-vm-a1-2
   nix develop --accept-flake-config .#minimal -c clan vars generate molten-vm-a3-1
   nix develop --accept-flake-config .#minimal -c clan vars generate britton-desktop
   ```

   - **Each guest run** creates the guest's sops machine key. It generates
     `openssh`, `openssh-cert` (signed with the shared `openssh-ca`),
     `state-version`, `nix-signing-key`, `user-password-brittonr` and
     `molten-cohort-node`. The first guest run creates the shared
     `molten-cohort-operator`; later guest runs, and the existing shared
     `berkeley-mono-font`, only add the guest as a recipient.
   - **The britton-desktop run** creates `molten-cohort-client`. Every other
     britton-desktop var already exists, and its default sops groups are
     unchanged.
   - **Prompts:** the molten generators ask nothing. The fleet's
     `user-password-brittonr` (Clan's `users` service, `prompt = true` for
     every NixOS machine) asks once per guest for `user-password`; press Enter
     to generate a random 6-word password. `berkeley-mono-font` would prompt
     for a tarball path, but it already exists, so it does not.

   Then create the operator's source-signer key. This is not a prompt; the
   script runs `clan secrets set … --user brittonr`:

   ```sh
   nix develop --accept-flake-config .#minimal -c modules/molten-cohort/generate-operator-keys.sh
   ```

   Run `clan vars check <machine>` for each machine, check the operator
   recipients as shown above, and commit `vars/`, `sops/` and
   `modules/molten-cohort/keys/`. Clan commits each vars generator itself.

3. **Sign the binding and its attestation** with the source-signer key, once
   per pinned revision R. Both are outputs of one derivation. Build the
   attestation on a build host with room for its closure (leviathan at R2),
   sign both outputs in that host's store, and verify it there: `--rebuild`
   also rebuilds the derivation and requires bit-identical outputs. Keep the
   verification record as cohort evidence.

   ```sh
   key() { clan secrets get molten-source-signer-key; }
   binding=$(nix eval --raw .#nixosConfigurations.molten-vm-bd1.config.services.molten.package)
   attestation=$(nix build --eval-store auto --store ssh-ng://leviathan --no-link --print-out-paths \
     "git+ssh://git@github.com/brittonr/aspen.git?rev=<R>#molten-startup-source-attestation")
   nix store sign --store ssh-ng://leviathan --key-file <(key) "$binding" "$attestation"
   ssh leviathan "$binding/bin/molten source-binding verify-attestation --rebuild \
     --nix \$(readlink -f \$(command -v nix)) \
     --public-key '$(cat modules/molten-cohort/keys/molten-source-signer.pub)' \
     --runtime $binding --attestation $attestation --out verification.preserves"
   ```

   Once the runtime binding is in britton-desktop's store (step 4), sign it
   there too: `nix store sign --key-file <(key) "$binding"`.

4. **Build all eight systems at once.** This builds the shared derivations once,
   instead of inside each host deploy. Guest builds inside britton-desktop
   deploys hung on stale Nix locks in March, which is why the chv-dev guests
   were disabled.

   ```sh
   nix build --no-link .#nixosConfigurations.{britton-desktop,aspen1,aspen3,molten-vm-bd1,molten-vm-bd2,molten-vm-a1-1,molten-vm-a1-2,molten-vm-a3-1}.config.system.build.toplevel
   ```

5. **Deploy the hosts** (`clan machines update britton-desktop`, then `aspen1`,
   then `aspen3`; see AGENTS.md for aspen3's tailnet path). A guest whose image
   does not exist yet is skipped (`ConditionPathExists`), so host activation
   never fails on it.

   britton-desktop and aspen3 run kernel 6.18 with stock EEVDF scheduling
   (`services.scx-loader.enable = false`). On 2026-11-30 aspen3 under
   `scx_bpfland` hit `kernel BUG at kernel/sched/core.c:6962` about 1.5 min
   after `molten-vm-a3-1` started, and rebooted. aspen1 (kernel 7.3) runs its
   guest under `scx_bpfland`.

6. **Bootstrap each guest** as root on its host. The host's
   `cloud-hypervisor-bootstrap` (`modules/cloud-hypervisor-vm/bootstrap.sh`)
   installs a prebuilt system, because root on aspen1 and aspen3 cannot fetch
   the private inputs:

   ```sh
   g=molten-vm-a1-1; host=root@aspen1.local
   tl=$(nix build --no-link --print-out-paths .#nixosConfigurations.$g.config.system.build.toplevel)
   nix copy --to "ssh-ng://$host" "$tl"
   ssh "$host" "TOPLEVEL=$tl cloud-hypervisor-bootstrap $g && systemctl start cloud-hypervisor-$g"
   ```

   On britton-desktop, run the last line locally with `sudo` (the system is
   already in the store). After step 5 each host already holds its guests'
   toplevels, because every `cloud-hypervisor-<guest>` unit pins one, so the
   copy is a no-op and the host's current system keeps `$tl` alive. Since R2 a
   guest carries only the runtime binding, so the 40 GiB default image is
   enough (a fresh guest uses about 2.4 GiB). R1's full-provenance binding
   (78.5 GiB) needed a 128 GiB image, which `molten-vm-bd1` still has.

   On 2026-11-30 the bootstrap on aspen3 twice failed at `mount` ("wrong fs
   type", with I/O errors on `loop0p1`) after `sgdisk` warned that the kernel
   still used the old partition table, and a stale `/dev/loop0p1` outlived the
   run. The third run, after removing the image, succeeded. Check `losetup -a`
   and remove the image before rerunning.

7. **Deploy each guest** the first time with
   `clan machines update <guest> --host-key-check none`. Strict checking and
   `tofu` both fail here: the fleet's known hosts already hold the guest's
   real host key, while the freshly installed image serves a key sshd
   generated at boot. The exposure is the host-local guest bridge only. The
   deploy uploads the guest's sops key and secrets; then restart sshd in the
   guest (`systemctl restart sshd`) so it serves the deployed key, and use
   strict checking from then on.

   `nixos-install` copies store paths without their signatures, so the Molten
   binding arrives unsigned and the node's source gate refuses to start
   ("source output has no signature by the independently selected key").
   Re-add the operator's signature in the guest's store once per guest:

   ```sh
   binding=$(nix eval --raw .#nixosConfigurations.<guest>.config.services.molten.package)
   nix store sign --store "ssh-ng://root@<guest address>" \
     --key-file <(clan secrets get molten-source-signer-key) "$binding"
   ```

8. **Verify:**

   ```sh
   ip route | grep 172.16                                    # on each host: the two other subnets via LAN
   nft list table inet cloud-hypervisor-forward              # cohort rules, counters
   ssh root@172.16.1.21 systemctl is-active molten molten-coordination
   ssh root@172.16.2.21 timedatectl timesync-status
   systemctl list-unit-files suspend.target sleep.target    # masked on the hosts
   ```

Later guest changes take effect with `clan machines update <guest>`. A VM
restart (`systemctl restart cloud-hypervisor-<guest>`) boots the kernel,
initrd and toplevel its host pins, so redeploy the host from the same revision
first. Host switches never restart a running guest, but they start a stopped
guest whose unit changed. A guest whose image lacks the toplevel its host pins
stops in initrd emergency mode ("Failed to start Find NixOS closure"); deploy
the host and the guest from one revision, or re-bootstrap the image from the
host's pinned toplevel. On a guest, `readlink -f /run/current-system` should
equal the `init=` path in its host's `systemctl cat cloud-hypervisor-<guest>`.

### Production admission

A committed environment policy alone admits the cohort, for its declared
environment and only on nodes running the startup source binding it names
(`source_binding_ref`). The operator dropped the signed approval, its key and its
30-day window on 2026-12-02, accepting that anyone who can push to Aspen's
`molten` and deploy (or write a node's state root) can admit production. Set
`productionAdmission` in `inventory/tags/molten-raft-cohort.json` to the
environment, with its exported `policy.preserves` and `environment.json` under
`modules/molten-cohort/production-admission/<environment>/`. Aspen's
`docs/live-raft-production-admission.md` gives the procedure: de-admit, upgrade,
campaigns in denial mode, bundle, author and check the policy, re-admit.

Production admission is enabled for `onix-home-lan-3vm-v1` via
`modules/molten-cohort/production-admission/onix-home-lan-3vm-v1/{environment.json,policy.preserves}`
bound to R7 startup source binding
`blake3:007703c2007e3706de26d2f77ef5721ac3db1f3e6bd39f364badf363ff3ae9fa`
(verified with `molten reliability verify-production-policy` -> `"decision": "pass"`).

### Voter topology & laptop voter retirement (`aspen3` -> `aspen2`)

The native host Molten/Kiln Raft voter quorum runs strictly on the three
always-on LAN hosts (`britton-desktop`, `aspen1`, `aspen2`; `nativeHostVoters`
in `inventory/tags/molten-raft-cohort.json` and `clusterNodes` in
`modules/kiln-fleet/lib.nix`). Portable laptop `aspen3` has been retired from
voting (`inhibitSleep = false`, `retiredLaptopVoter = "aspen3"`) so unplugging
or suspending `aspen3` never disrupts consensus quorum. Legacy VM guest
definitions (`molten-vm-*`) and their SOPS machine keys remain intact for
reproducible campaign replay and rollback.

### Grants

Grants are capped at 24 h (`grantLifetimeMs` = 86400000). Aspen's renew timer
runs on `renewOnCalendar` (00:00 and 12:00): it re-derives the grants and
restarts the coordination service. Schedule campaigns away from those times.

### Campaigns

The evidence campaigns run Aspen's `molten reliability campaign` as brittonr
on britton-desktop, against the selections in
`evidence/molten-raft-cohort/onix-home-lan-3vm-v1/campaigns/selections/`.
`deployment.ncl` there records every deployed value, and `export.sh`
re-derives the selections from the pinned Aspen source after checking each
digest against its store path. Every selection runs in denial mode.

The controller needs, under `/run/user/1555/molten-controller` (RAM, mode 0700):

- `client.key`, copied from britton-desktop's root-only
  `/run/secrets/vars/per-machine/britton-desktop/molten-cohort-client/client.key`;
- `keys/{client.key,operator.key,public/keys.json}`. The coordination
  `operator.key` and the public manifest are copied from a guest's
  `/run/molten-cohort/keys`: `molten reliability live-authority --controller`
  signs each member's client grant with the operator key, so the controller
  holds it for the campaign as well;
- `authority/<guest>/`, one provisioned root per member:

  ```sh
  m=$binding/bin/molten; c=/run/user/1555/molten-controller
  mkdir -p "$c/lowered"
  $m reliability live-authority --cohort "$cohort_file" --keys "$c/keys" --controller --out "$c/lowered"
  for g in molten-vm-bd1 molten-vm-a1-1 molten-vm-a3-1; do
    $m reliability provision --state-root "$c/authority/$g" --operator-key "$c/lowered/$g/operator-key.json" \
      --policy "$c/lowered/$g/policy.json" --grant "$c/lowered/$g/grant.json" --probe-key "$c/lowered/$g/probe-key.json"
  done
  ```

The controller's grants expire 24 h after `live-authority` runs; derive them
again (into fresh directories) for a later campaign. Then run each selection
into an empty directory and keep it under `runs/`:

```sh
$m reliability campaign --config selections/no-fault.json --out runs/no-fault
```

The `resource-soak` selection measures 11 h 30 min, not the 24 h Aspen's
`cohort-campaign.ncl` authors: the soak requires one unchanged coordination
PID for its whole span, and the grant renewal at 00:00 and 12:00 UTC restarts
the coordination service. Start it just after a renewal.

## Sleep

A sleeping host pauses its guests, which is a crash-stop outside the declared
failure model. On hosts with `inhibitSleep` (all three), the
`molten-raft-cohort-host` tag:

- masks `sleep`, `suspend`, `hibernate`, `hybrid-sleep` and
  `suspend-then-hibernate`;
- sets logind's lid, suspend-key, hibernate-key and idle actions to `ignore`.

That matters most on aspen3, a laptop whose lid and low-battery rule otherwise
suspend it. To let britton-desktop sleep between campaigns, set its
`inhibitSleep` to false.

## Non-claims

- Single L2 LAN only, with routed VM subnets.
- Static membership.
- No disk-loss recovery.
- The coordination operator key is on every guest.
- The physical hosts are co-tenant workstations and servers.
- Admission, when granted, is for `onix-home-lan-3vm-v1` alone.
