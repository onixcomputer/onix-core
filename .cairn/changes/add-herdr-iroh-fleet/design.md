## Context

The requested NixOS fleet is `aspen1`, `aspen2`, `aspen3`, `bonsai`, and
`britton-desktop`; the Herdr account is `brittonr`. The bot's supplied public
endpoint ID is
`8f9a3e1c7b464c60cce5bccf653b043ff444c2fa524828a2f7a66d0495153311`.
That value authorizes the bot on the hosts. It is not any host's endpoint ID,
and this change does not generate or rotate the bot's key.

Relevant accepted requirements are the Herdr fleet installation and managed
profile requirements in `../../specs/workstation-tools/spec.md`. This change
adds a relay around existing Herdr instances rather than changing those
requirements or Herdr itself.

Upstream sources consulted for this design:

- [Repository README](https://github.com/brittonr/herdr-iroh): endpoint roles,
  socket selection, security policy, relays, and live `ping` behavior.
- [NixOS module](https://github.com/brittonr/herdr-iroh/blob/main/nix/module.nix):
  service user, persistent state, default policy, permissions, and reload.

The parent reports the input locked to
`e7a28690648a48061ad5994b6eca572b3dd0db04` and the shared configuration
written/imported by all five machine configurations. The moving-source
references above explain the design; they are not deployment evidence.

## Observed Baseline (2026-11-04)

The following observations were supplied by the parent investigation. No
activation, host endpoint identity, or successful relay call has yet been
supplied. On Aspen1 and Aspen2, `herdr session list` reports the `default`
session stopped, and `ss` shows no Herdr sockets. Preserve that stopped state;
the requested relay rollout does not authorize starting terminal sessions.

| Machine | Observed management access | Observed socket/account baseline | Relay baseline | Deployment and live verification |
| --- | --- | --- | --- | --- |
| `aspen1` | SSH works at `root@aspen1.local` | `brittonr` UID 1555; default session stopped; no Herdr sockets in `ss`; release-default socket absent | No `herdr-iroh.service` or `/var/lib/herdr-iroh` observed | Relay rollout pending; preserve stopped backend and report backend readiness separately |
| `aspen2` | SSH works at `root@100.82.25.30` | `brittonr` UID 1555; default session stopped; no Herdr sockets in `ss`; release-default socket absent | No `herdr-iroh.service` or `/var/lib/herdr-iroh` observed | Relay rollout pending; preserve stopped backend and report backend readiness separately |
| `aspen3` | SSH works at `root@100.108.13.4` | `brittonr` UID 1555; live default socket owner `brittonr`, mode `0600`; local `ping` returned `pong`, Herdr v0.9.3, protocol 22 | No `herdr-iroh.service` or `/var/lib/herdr-iroh` observed | Relay activation/ID pending; local backend readiness observed; user's remote ping is post-handoff |
| `bonsai` | SSH to `root@100.126.162.16` and `root@bonsai.bison-tailor.ts.net` times out; `bonsai.local` DNS lookup times out | Not observed | Not observed | Pending; Tailscale `Online=false`, `LastSeen=2026-10-25T22:05:45.1Z`; offline/access blocker |
| `britton-desktop` | SSH works at `root@britton-desktop` | `brittonr` UID 1555; live default socket owner `brittonr`, mode `0600`; local `ping` returned `pong`, Herdr v0.9.0, protocol 22 | No `herdr-iroh.service` or `/var/lib/herdr-iroh` observed | Relay activation/ID pending; local backend readiness observed; user's remote ping is post-handoff |

No host endpoint IDs or endpoint tickets have been observed. They are
intentionally not populated from examples, hostnames, or the supplied bot ID.
Bonsai's ownership, UID, socket path, relay state, and identity remain unknown.
The observed timeouts and Tailscale status are evidence-backed blockers; their
underlying cause is not established.

## Decisions

### One upstream module and one shared fleet configuration

Add `inputs.herdr-iroh.url = "github:brittonr/herdr-iroh"` and make its
`nixpkgs` input follow the root input. Use
`inputs.herdr-iroh.nixosModules.herdr-iroh` rather than a second hand-written
unit or relay implementation. Put the shared options in
`inventory/tags/common/herdr-iroh.nix` and import that configuration in all
five machine configurations. Ground socket selection in each host's observed
session configuration and availability. A stopped default session may retain
the configured default path while the relay listens without a backend socket.
Existing packages, Home Manager profiles, and unrelated services remain intact.

### Authorize the bot with full upstream policy

Set `services.herdr-iroh.allowedPeers.britton-grok.endpointId` to the exact
supplied bot endpoint above. Retain the upstream `methods = "full"` default;
do not accidentally narrow it to reads or replace the requested identity.
Upstream always refuses `server.stop` and `server.live_handoff`, even under
`full` or an explicit matching method list. All other methods, including
mutating methods and `server.reload_config`, are permitted by that policy.
Permission does not mean those methods need to be exercised during acceptance.
Do not invoke stop, handoff, reload, prompts, or pane mutations on live sessions
merely to prove access.

### Use the Herdr socket owner's identity and actual socket

Set `services.herdr-iroh.user = "brittonr"`. Herdr's existing socket is mode
`0600`; do not widen its permissions, run the relay as root, or change socket
ownership to bypass access. The upstream unit leaves `ProtectHome` off so the
service can reach the socket in the user's home.

For each host, inspect the existing process/session and socket before selecting
`socketPath`. The release default is
`/home/brittonr/.config/herdr/herdr.sock`; Aspen1 and Aspen2 have an observed
stopped `default` session, so their relay may target that path without starting
Herdr. Upstream permits its listener to start when the backend socket is absent.
Where a socket is live, confirm it belongs to `brittonr` and record the result
of a bounded, non-mutating local Herdr `ping` as that account. One relay talks
to one selected socket. Do not invent sessions or alternate paths, launch a
replacement Herdr, restart existing work, or start a previously stopped session
to manufacture a successful backend check. Record backend availability and
ping results separately from relay deployment/listener readiness. Missing
backend readiness blocks a claim of usable Herdr API access, not deployment
of the requested authenticated endpoint listener.

### Persist service-owned identity outside the store

Use the upstream default state directory `/var/lib/herdr-iroh`, managed with
`StateDirectory=herdr-iroh`, `StateDirectoryMode=0700`, service user
`brittonr`, and `UMask=0077`. The service creates its `secret_key` there with
mode `0600`; its endpoint ticket is persistent public connection information.
The key is runtime state, not a Nix path, literal, derivation input, or
repository file. Do not copy its contents into evidence or logs.

Before first activation, check for an existing service key/state and preserve
it. Absence was observed on four reachable hosts, not on Bonsai. Initial
creation of a missing per-host key is permitted; replacement or rotation of
an existing key is not. Never use `keygen --force`, delete state, or substitute
a user's unrelated `~/.local/state/herdr-iroh` identity. Only read the service
ID after the service key exists: upstream `id` creates a key when missing.
For the configured default state directory, read the existing identity as
`brittonr` with `herdr-iroh id --state-dir /var/lib/herdr-iroh`; plain `id`
would select a different state directory. Record only actual returned public
host IDs, associated with the verified machine name.

### Outbound relays, no inbound firewall changes

Keep `services.herdr-iroh.relays` enabled. iroh's encrypted outbound relay
connections permit endpoint-ID dialing without inbound firewall exceptions.
Do not add TCP/UDP ports, firewall rules, a TCP MCP listener, or direct-only
bind/ticket requirements. The host's server configuration is an allowlist of
bot identities; the bot's client mapping uses each observed host identity.
Those two directions must not be confused.

### Non-disruptive, host-by-host activation and verification

The parent owns implementation, builds, deployment, and runtime verification.
Before activation, record the selected current system and the identities of
protected Herdr, agent, and session processes. Review the activation boundary
so unrelated pending repository work is not silently deployed. No deployment
may restart Herdr, stop/replace its server, disrupt an agent/session, rotate
keys, reboot a host, or repair an unrelated problem. Starting the new relay is
not permission to restart Herdr. Reloading an existing relay's allowlist via
upstream `SIGHUP` preserves its endpoint; a socket path change instead requires
careful relay-specific handling, not a Herdr restart.

Record these independent rollout and backend fields for every host:

1. The actual selected/deployed configuration and service user, socket path,
   bot peer ID/full policy, persistent state location, and unchanged inbound
   firewall policy. Evaluation/build results must be labeled separately from
   activation and live results.
2. Backend state: session running/stopped, socket presence and owner/mode when
   present, and the observed local non-mutating `ping` result as `brittonr`
   when usable. For stopped sessions, record unavailable/not exercised rather
   than starting Herdr or claiming a successful backend check.
3. Listener state: active `herdr-iroh.service` and an observed ready/public
   identity from its service state. Verify owner/mode and persistence without
   reading secret key bytes. Reconcile any existing ID against the preserved
   identity. Listener readiness does not establish backend readiness.
4. User-owned post-handoff verification: the user will add the delivered host
   IDs to the bot configuration and perform authorized bot-to-host pings later.
   This is not an operator deployment prerequisite or an open operator task.
   Only the bot's public endpoint was supplied; never request, copy, or
   impersonate its private key. Record any later user-supplied result as such.
   A real remote `pong` establishes end-to-end API readiness; local unit,
   configuration, or backend `pong` evidence does not establish that result.
5. Continuity of existing Herdr/agent/session processes, preservation of
   previously stopped sessions and any existing relay identity, and no
   unrelated activation or firewall change.

Relay rollout may complete on a host with an intentionally stopped backend
once its listener/configuration/identity deployment is evidenced and backend
unavailability is explicitly disclosed. Do not conflate that status with
end-to-end Herdr API readiness or claim an unobserved remote call succeeded.

Use bounded, non-mutating requests for live acceptance. Policy inspection and
upstream implementation establish the stop/handoff refusal; do not send those
calls to production merely to test the guard. An explicit rejection test is
not required to authorize an unsafe request against live work.

## Risks / Trade-offs

- `full` grants broad control of Herdr to the supplied bot; this is intentional,
  not a read-only integration. The two hard denials do not eliminate other
  mutating methods.
- An active relay can exist without a usable local Herdr socket. Report relay
  listener readiness and backend/API readiness separately; neither a unit nor
  a public ID proves a successful backend call.
- Outbound relay access may be unavailable independently of SSH or local
  sockets. Record the failing layer and host rather than asserting fleet-wide
  success.
- First startup establishes a host identity only if none already exists.
  Unintended state-directory changes or reading the wrong `id` would produce
  misleading client mappings or rotate the advertised identity.
- Bonsai is presently inaccessible on the observed management route. Leave
  its tasks open until real evidence is available; do not infer its state
  from other machines.

## Evidence and Completion Boundary

All five selected configurations evaluated with the exact supplied peer,
`methods = "full"`, user `brittonr`, and `/var/lib/herdr-iroh`. The root-pinned
package built as `/nix/store/xgaihyh4wxvcwq3layrnj9w0ivmdz307-herdr-iroh-0.1.0`;
its 14 unit tests and one upstream integration test passed. A throwaway real
relay under the upstream address-family restrictions connected to an iroh
relay, advertised readiness, and rejected an unlisted client with `endpoint
not allowed (code 1)`. Its service, test key state, and client/configuration
scaffolding were removed. This smoke identity is not a fleet host ID.

Native validation and proposal/design/tasks gates ran through the canonical
Cairn source checkout and explicit generated policy. Their structural receipts
are in [evidence/lifecycle.json](evidence/lifecycle.json); runtime acceptance
comes from the exercised services and preservation evidence, not those gates.

The initial working-lock build failed its existing Qwen admission assertion.
The approved root-cause source repair is detailed below. Merely overriding the
two Nixpkgs/onixpkgs revisions built full systems but was not a safe deployment
lineage: other inputs and their consumer APIs still differed from live state.
Those artifacts were held. Final parent deployments compose the complete
retained source/input graph with only the requested shared relay module/input,
without weakening admission or supported pre-switch checks.

Per-host evidence is retained in [evidence/rollout.json](evidence/rollout.json),
[evidence/aspen1.json](evidence/aspen1.json),
[evidence/aspen2.json](evidence/aspen2.json),
[evidence/aspen3.json](evidence/aspen3.json), and
[evidence/britton-desktop.json](evidence/britton-desktop.json). All four reachable
hosts have active/enabled relays and service-owned public IDs independently
read by the parent. Aspen1/Aspen2 stopped sessions were preserved; existing
Aspen3/desktop backends still answer local `pong`.

Aspen2's first working-tree artifact was rejected on secret/service drift. Its
activated full generation extends published deployed source
`1cc80590a5021c9e3ec686d1d9fff4ab20154c75` with the captured relay module/input.
The parent executed the immutable replay and obtained the exact deployed
generation again. Captured source snapshots have durable local Nix GC roots.

The first desktop/Aspen3 artifacts were rejected on application downgrades,
compositor-unit changes, and the removed Dix API. The retained complete source
`/nix/store/72nlf71zz0pnr6mm47yfd8yjnllw1wpp-source` was evaluated and built
with the requested shared relay module/input. It is scope-matched, not falsely
claimed byte-identical to the original old deployment source. Final desktop
generation 878 and Aspen3 generation 103 passed supported narrow-scope
previews. The desktop's pre-switch checker is exactly the previously running
checker and uses supported `dix diff`; no check was bypassed.

All 39 desktop and 25 Aspen3 SOPS contracts/manifests were unchanged. All 27
desktop and 16 Aspen3 protected process identities/start times were preserved,
including Herdr, Niri, and the desktop's Qwen PID 4054998. Qwen remains on
`/nix/store/aj5wfbg0slndcp7szj9h9jggqczli77c-qwen38-0.1.0`. The apparent new
Aspen3 Grok system entry is the exact 0.77.0 package already installed in its
user profile under the existing Grok lifecycle change; the user profile and
running application were not changed or launched.

Both parent switches returned 4 from documented pre-existing failed units;
the exact new system/profile and healthy relay were verified afterwards.
Aspen3's later readback had no failed units. No unrelated runtime repair was
performed. Temporary copy/build roots and wrappers were removed after smoke
proof; only the two source-snapshot GC roots needed for replay are retained.

| Host | Observed public endpoint ID | Local Herdr backend |
| --- | --- | --- |
| aspen1 | `301ce04a6d7ebba68b03a438dd8cb986cb7f1475ea26d1234b6d7c4f81853f02` | Stopped session preserved |
| aspen2 | `931d336d54af7b5758ead77a40e340506e709e8c9f41f902cbfe2270e78d4ccb` | Stopped session preserved |
| aspen3 | `700c67336e748ea04824512dfd47df2050fa7ff8a07f8560d5e2359e1c1528dc` | Existing local pong verified |
| britton-desktop | `fd84a45387385d77e9ce2f5fa92548c42e412bbe54e83c18e441065bea30d115` | Existing local pong verified |
| bonsai | Not observed: management access unavailable | Unknown; not changed |


Bonsai's offline deployment remains open. No non-NixOS Herdr installation is
declared in the repository; the known Darwin host `britton-air` could not be
inspected because SSH to `192.168.1.60` returned `No route to host`, and it
was absent from the observed Tailscale peers. Its manual installation state is
unknown, not asserted absent.

Keep the change active for incomplete host deployment/ID work. The user's
later bot configuration and authorized pings are post-handoff work, not
operator acceptance prerequisites.

## Approved Build Repair and Priority Slime Request

The operator selected **Repair full system builds** rather than temporary
runtime relay units or deferring build-blocked hosts. This expands the repair
scope while retaining the Qwen admission assertion and session-preservation
boundary. No temporary production relay-unit shortcut was selected.

Comparing the selected and admitted Qwen derivations isolated the stale
`tenstorrent-nix` source: its TT-Metal 0.77 runtime and service source differ
from the admitted TT-Metal 0.78 inputs. Published source
`5ed5e90cdd265443fa2f9b73e4ce46aeaa71837a`, evaluated with the existing admitted
Nixpkgs pin, reproduces both
`/nix/store/aj5wfbg0slndcp7szj9h9jggqczli77c-qwen38-0.1.0` and its exact
derivation `/nix/store/9lypxrbqnjjswl8pzpbbl8gc92sgaw21-qwen38-0.1.0.drv`.
The lockfile now selects that published Tenstorrent revision. The admission
assertion is unchanged; no store-path substitute or model-policy change was
introduced. The gateway now applies the same `prompt_toolkit` and `markdown`
metadata relaxation already required by the pinned Hermes 0.22.2 CLI.

Concurrent host evaluations initially exposed an evaluation-cache SQLite lock
timeout; commands now disable that cache. A remaining daemon response wait was
traced to a bootstrap-file store lock held by disconnected worker 2789559,
whose original client was absent and which had no build children. That worker
ignored SIGTERM and was removed individually with SIGKILL; the lock released
and the host builds completed. Its global-GC dependency was also diagnosed; the
disconnected collector received SIGTERM but was not force-killed. The system
Nix daemon was never restarted and no store-lock file was unlinked. This did
not disable package tests, admission checks, or activation checks. Aspen3's copy
uses a short-lived root-owned daemon wrapper with `min-free = 0` to avoid its
documented receiving-store auto-GC stall; the first copy completed and the
wrapper was removed without activating the unsafe artifact.

The additional Slime request sets Aspen1's group prefix list to one empty
string, not an empty list. A real isolated Renews server accepted authenticated
`NEWGROUP alt.namespace-smoke` with `231 ... group created`, rejected an
unauthenticated request with `480 authentication required`, and rejected
`alt..invalid` with `441` name-validation failure. `LIST NEWSGROUPS` showed
only the valid test group. The fixture allowed authentication over its isolated
loopback connection; production's secure-auth setting was not changed. The
smoke server, databases, and test credential were removed. No production group
was created and `alt.bots` remains the user's action. Aspen1 generation 620 is
now live with active Renews. The parent read its actual ExecStart TOML:
`group_prefixes = [ "" ]`, `group_creates_per_day = 0`, `max_groups = 0`, and
`post_rate_per_minute = 0`.

