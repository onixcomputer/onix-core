## Phase 1: Shared Configuration

- [x] [serial] Add and lock `github:brittonr/herdr-iroh` with its `nixpkgs` following the root input; import its upstream NixOS module through `inventory/tags/common/herdr-iroh.nix` in all five machine configurations. Parent reports lock revision `e7a28690648a48061ad5994b6eca572b3dd0db04` and shared configuration imports complete. r[onix.herdr_iroh.fleet.configuration]
- [x] [serial] Configure user `brittonr`, the exact `britton-grok` bot endpoint, upstream default `full` policy, outbound relays, and persistent `/var/lib/herdr-iroh` runtime state without embedding secrets or changing inbound firewall rules. All five selected service configurations evaluated successfully. r[onix.herdr_iroh.fleet.authorization] r[onix.herdr_iroh.fleet.identity] r[onix.herdr_iroh.fleet.network]
- [x] [serial] Record the selected input revision and per-host evaluated settings/build evidence separately from actual activation and live results; preserve unrelated packages, profiles, services, and pending work. All five configurations were evaluated; four live activations and Bonsai's unobserved build/runtime state are explicitly separated in aggregate/per-host evidence. r[onix.herdr_iroh.fleet.configuration] r[onix.herdr_iroh.fleet.preservation] r[onix.herdr_iroh.fleet.evidence]

## Phase 2: Aspen1

- [x] [serial] Record Aspen1's existing backend state: default session stopped, release-default socket absent, and no Herdr listeners in `ss`. Preserve the stopped session; local backend ping is unavailable, not successful. r[onix.herdr_iroh.fleet.socket]
- [x] [serial] Record protected process/stopped-session and identity baselines; activate only the intended relay listener on `aspen1` through `root@aspen1.local`, preserving runtime state, keys, firewall policy, and existing work. Generation 620 activated with a narrow reviewed scope; see `evidence/aspen1.json`. r[onix.herdr_iroh.fleet.preservation] r[onix.herdr_iroh.fleet.identity]
- [x] [serial] Record Aspen1's active relay, actual public endpoint ID from service state, permissions, and preservation evidence; deliver its name/ID with backend-unavailable status. Parent independently read active service state and the service-owned public ID; default Herdr remains stopped. r[onix.herdr_iroh.fleet.evidence]

## Phase 3: Aspen2

- [x] [serial] Record Aspen2's existing backend state: default session stopped, release-default socket absent, and no Herdr listeners in `ss`. Preserve the stopped session; local backend ping is unavailable, not successful. r[onix.herdr_iroh.fleet.socket]
- [x] [serial] Record protected process/stopped-session and identity baselines; activate only the intended relay listener on `aspen2` through `root@100.82.25.30`, preserving runtime state, keys, firewall policy, and existing work. Generation 16 extends the published deployed baseline with only the captured relay module/input; see `evidence/aspen2.json`. r[onix.herdr_iroh.fleet.preservation] r[onix.herdr_iroh.fleet.identity]
- [x] [serial] Record Aspen2's active relay, actual public endpoint ID from service state, permissions, and preservation evidence; deliver its name/ID with backend-unavailable status. Parent independently read active service state, service-owned public ID, state/key metadata, and the preserved absent backend socket. r[onix.herdr_iroh.fleet.evidence]

## Phase 4: Aspen3

- [x] [serial] Record Aspen3's existing default socket, owner `brittonr`, mode `0600`, and successful local `pong` (Herdr v0.9.3, protocol 22) supplied by the parent. This is local backend readiness, not an authorized remote ping. r[onix.herdr_iroh.fleet.socket]
- [x] [serial] Record protected process and identity baselines; activate only the intended relay on `aspen3` through `root@100.108.13.4`, preserving runtime state, keys, firewall policy, and existing work. Generation 103 retained all 16 protected process identities, exact SOPS/HM contracts, and the existing Grok user profile; see `evidence/aspen3.json`. r[onix.herdr_iroh.fleet.preservation] r[onix.herdr_iroh.fleet.identity]
- [x] [serial] Record Aspen3's active relay, actual public endpoint ID from service state, permissions, and preservation evidence; deliver its name/ID with the separately observed local backend result. Parent independently read the active service, matching system/profile, identity, modes, and existing local `pong`. r[onix.herdr_iroh.fleet.evidence]

## Phase 5: Bonsai

- [ ] [serial] Obtain authorized management access to `bonsai`; Tailscale reports offline and the observed IP/FQDN SSH attempts and mDNS lookup time out. Do not repair unrelated networking as part of this change. r[onix.herdr_iroh.fleet.evidence] r[onix.herdr_iroh.fleet.preservation]
- [ ] [serial] Record Bonsai's actual account, session/socket availability, and any existing relay identity. Check local `ping` only if a live session already exists; preserve stopped sessions and disclose backend readiness separately. r[onix.herdr_iroh.fleet.socket] r[onix.herdr_iroh.fleet.identity]
- [ ] [serial] Record protected process/stopped-session and identity baselines; activate only the intended relay on `bonsai`, preserving runtime state, keys, firewall policy, and existing work. r[onix.herdr_iroh.fleet.preservation] r[onix.herdr_iroh.fleet.identity]
- [ ] [serial] Record Bonsai's active relay, actual public endpoint ID from service state, permissions, and preservation evidence; deliver its name/ID with actual backend readiness. No ID or deployment result is currently observed. r[onix.herdr_iroh.fleet.evidence]

## Phase 6: Britton Desktop

- [x] [serial] Record the desktop's existing default socket, owner `brittonr`, mode `0600`, and successful local `pong` (Herdr v0.9.0, protocol 22) supplied by the parent. This is local backend readiness, not an authorized remote ping. r[onix.herdr_iroh.fleet.socket]
- [x] [serial] Record protected process and identity baselines; activate only the intended relay on `britton-desktop` through `root@britton-desktop`, preserving runtime state, keys, firewall policy, and existing work. Generation 878 is live; all 27 protected process identities were preserved, including Qwen PID 4054998. See `evidence/britton-desktop.json`. r[onix.herdr_iroh.fleet.preservation] r[onix.herdr_iroh.fleet.identity]
- [x] [serial] Record the desktop's active relay, actual public endpoint ID from service state, permissions, and preservation evidence; deliver its name/ID with the separately observed local backend result. Parent independently read service/key metadata, public ID, existing local `pong`, and the unchanged admitted Qwen package/process. r[onix.herdr_iroh.fleet.evidence]

## Phase 7: Evidence Handoff

- [x] [serial] Deliver only observed machine-name/public-host-ID mappings and per-host backend readiness; distinguish the supplied authorized bot ID from each host ID. Four observed IDs are recorded in the final design table and final aggregate readbacks; no Bonsai or Darwin substitute ID was generated and no secret bytes were accessed. r[onix.herdr_iroh.fleet.identity] r[onix.herdr_iroh.fleet.evidence]
- [x] [serial] Consolidate activation/ID evidence and blockers in `design.md`; retain Bonsai's open offline deployment work and explicitly distinguish configuration/build, active listener, and local backend readiness. Keep the change active for access-blocked work; user-owned remote bot pings are not claimed. r[onix.herdr_iroh.fleet.evidence]

The user owns adding delivered host IDs to the bot configuration and performing
authorized bot-to-host pings later. Those activities are not operator tasks or
activation prerequisites; only the bot's public endpoint is available here.

## Current Evidence and Blockers

- Evidence is in `design.md`, `evidence/rollout.json`, and per-host JSON records.
  Aspen1/Aspen2/Aspen3/desktop generations 620/16/103/878 are active, with all
  four public IDs, matching profiles, and service metadata read by the parent.
- Aspen1 and Aspen2 default sessions remain stopped with absent sockets. Their
  independent relay listeners are healthy; no backend or authorized bot ping
  is claimed.
- Bonsai: Tailscale `Online=false`, `LastSeen=2026-10-25T22:05:45.1Z`;
  SSH to `root@100.126.162.16` and `root@bonsai.bison-tailor.ts.net` times
  out, and `bonsai.local` DNS lookup times out. Account, socket, service,
  and host endpoint ID remain unobserved.
- Aspen3 and desktop retain their existing local `pong` backends, respectively
  v0.9.3 and v0.9.0, protocol 22. Initial artifacts were held; corrected full
  source compositions passed supported previews without protected restarts,
  downgrades, secret migration, or altered firewall policy.
- All 16 Aspen3 and 27 desktop protected process identities were preserved.
  Qwen retained PID 4054998 and its exact admitted package. Existing unrelated
  activation failures were documented, not hidden or repaired.
- User-owned authorized bot pings have not been performed. Bonsai's public ID
  and any non-NixOS installation remain unobserved.
- Real package/full-system builds, isolated relay/denied-client and Renews
  namespace/auth smokes, actual Hermes CLI launch, and live host readbacks are
  recorded. Canonical Cairn validation and proposal/design/tasks gates pass;
  final lifecycle receipts are in `evidence/lifecycle.json`.

## Phase 8: Approved Full-System Build Repair

- [x] [serial] Compare the selected and admitted Qwen derivations; update the stale `tenstorrent-nix` input to published `5ed5e90cdd265443fa2f9b73e4ce46aeaa71837a`, which reproduces the admitted package output and `.drv` without bypassing its assertion. r[onix.herdr_iroh.build_repair.qwen]
- [x] [serial] Complete full-system builds and repair remaining root-cause build failures without bypassing the Qwen assertion. Both parent host systems built in `artifact://209`; the actual gateway package built and its CLI ran with isolated state. Initial activation artifacts were held on scope/API drift, not falsely declared deployable. r[onix.herdr_iroh.build_repair.qwen]
- [x] [serial] Review corrected desktop activation scope and retain the admitted Qwen serving process during the switch; preserve all existing terminal/compositor processes. Supported preview passed with unchanged checks and SOPS manifests; generation 878 retained all protected processes and Qwen PID 4054998 on the admitted package. r[onix.herdr_iroh.build_repair.qwen] r[onix.herdr_iroh.fleet.preservation]

## Phase 9: Priority Slime Usenet Namespace Change

- [x] [serial] Set Aspen1 `services.renews-iroh.groupPrefixes = [ "" ];`, preserving authentication, name validation, and the three zero quotas. r[onix.renews.group_prefixes.all] r[onix.renews.group_prefixes.deploy]
- [x] [serial] Exercise the real Renews server with isolated state to verify authenticated creation outside `bots.` while rejecting malformed names and unauthenticated requests; remove the smoke state without touching production groups or credentials. r[onix.renews.group_prefixes.all]
- [x] [serial] Deploy the updated Aspen1 generation and read back the running Renews configuration with the empty-string prefix and all three zero quotas. Generation 620 is live; parent read the actual ExecStart TOML and active Renews state. Leave creation of `alt.bots` to the user. r[onix.renews.group_prefixes.deploy]
