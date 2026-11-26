# Herdr iroh Fleet Specification Delta

## ADDED Requirements

### Requirement: Shared relay configuration for the complete fleet r[onix.herdr_iroh.fleet.configuration]

onix-core MUST configure the upstream `github:brittonr/herdr-iroh` NixOS
module on `aspen1`, `aspen2`, `aspen3`, `bonsai`, and `britton-desktop`.
The input's `nixpkgs` MUST follow the root `nixpkgs`. Each machine MUST import
the shared `inventory/tags/common/herdr-iroh.nix` configuration. The shared
configuration MUST enable `herdr-iroh.service` as `brittonr` while preserving
existing Herdr packages and managed user profiles.

#### Scenario: Every requested machine selects the relay

- GIVEN the five requested NixOS machine configurations
- WHEN their relay configuration is selected
- THEN each MUST use the upstream NixOS module and shared configuration
- AND the input MUST follow the root `nixpkgs`
- AND the service MUST run as `brittonr`, not root
- AND no requested host may be silently omitted because it is unreachable

### Requirement: Exact bot identity with full upstream policy r[onix.herdr_iroh.fleet.authorization]

Every selected host MUST authorize
`8f9a3e1c7b464c60cce5bccf653b043ff444c2fa524828a2f7a66d0495153311`
as `services.herdr-iroh.allowedPeers.britton-grok.endpointId` with the upstream
default `full` method policy. The policy MUST allow all Herdr methods except
upstream's always-denied `server.stop` and `server.live_handoff`. The change
MUST NOT narrow the requested policy to read-only methods or bypass those
hard denials.

#### Scenario: The authorized bot uses the host

- GIVEN the supplied bot endpoint is configured as `britton-grok`
- WHEN it makes an authenticated request to that host
- THEN the upstream full policy MUST apply, including its non-denied mutating methods
- AND `server.stop` and `server.live_handoff` MUST remain refused before reaching Herdr
- AND a different unlisted endpoint MUST NOT gain access merely by knowing the host ID

### Requirement: Respect observed socket and session state r[onix.herdr_iroh.fleet.socket]

For each host, socket selection MUST follow its observed Herdr session
configuration and availability. The relay MUST run as `brittonr`, the intended
Herdr socket owner. A live socket MUST retain its existing restrictive owner
permissions. A stopped default session MAY retain the configured default
socket path while the relay starts without a backend socket. The change MUST
NOT widen socket permissions, change ownership to bypass access, restart
Herdr, or start/create a terminal session to manufacture backend readiness.
Missing sockets MUST be reported as backend unavailable, not as a blocker to
upstream relay listener activation or reading its public endpoint ID.

#### Scenario: A release-default socket exists

- GIVEN an existing `brittonr` Herdr session with a mode `0600` socket
- WHEN that socket is selected for the relay
- THEN a bounded local non-mutating `ping` as `brittonr` MUST return Herdr's `pong`
- AND the selected path, owner, and mode MUST be recorded
- AND the existing session MUST remain running

#### Scenario: A default socket path is absent

- GIVEN `herdr session list` reports the default session stopped and no Herdr socket listeners are observed
- WHEN the relay is configured for the default socket path
- THEN the relay MAY listen and establish its service identity without a backend socket
- AND the existing stopped session MUST remain stopped
- AND backend ping readiness MUST be reported as unavailable, not successful
- AND no named session or alternate socket may be invented

### Requirement: Persistent service-owned identity without rotation r[onix.herdr_iroh.fleet.identity]

Each host's relay secret key MUST remain service-owned runtime state under
`/var/lib/herdr-iroh`, outside the Nix store and repository, with directory
mode `0700` and secret key mode `0600`. The persistent endpoint ticket MUST use
that same service state. Existing host and bot keys MUST NOT be replaced,
rotated, exposed, or confused with a user's separate default state. Initial
creation of a missing host service key is permitted; forced key generation is
not. Evidence MUST record only actual observed public endpoint IDs associated
with the correct machine names, never placeholders or copied bot IDs.

#### Scenario: An existing relay identity survives activation

- GIVEN an existing service key under `/var/lib/herdr-iroh`
- WHEN the configuration is activated or its peer policy is reloaded
- THEN the existing key and advertised public identity MUST be preserved
- AND the key MUST remain accessible only through the intended service-owned runtime permissions
- AND no secret bytes may enter the store, source, logs, or acceptance evidence

#### Scenario: A host has no service identity yet

- GIVEN observation confirms that the host has no existing service key
- WHEN the relay first creates its persistent key
- THEN its public endpoint ID MUST be read from that actual service state
- AND a later identity read MUST use `/var/lib/herdr-iroh`, not an unrelated login state directory
- AND the supplied bot ID MUST remain only the authorized peer identity, not the host identity

### Requirement: Outbound relays without inbound firewall changes r[onix.herdr_iroh.fleet.network]

The configuration MUST retain outbound iroh relay support and MUST NOT add
inbound TCP/UDP openings, firewall exceptions, or a network-facing MCP
listener. This change MUST NOT replace the selected design with direct-only
binding or require tickets to compensate for disabled relay support.

#### Scenario: The bot reaches a host behind the existing firewall

- GIVEN the host's existing inbound firewall policy
- WHEN the authorized bot dials the observed host endpoint through iroh
- THEN the service MUST use the enabled relay-capable transport
- AND the existing inbound firewall policy MUST remain unchanged

### Requirement: Preserve Herdr, agents, sessions, and unrelated state r[onix.herdr_iroh.fleet.preservation]

Deployment MUST NOT restart, stop, hand off, or replace Herdr; disrupt existing
agents or sessions; rotate keys; reboot hosts; or activate unrelated repairs.
Existing packages, user profiles, and unrelated services MUST remain intact.
Protected process and identity baselines MUST be recorded before activation
and compared afterward. Starting a new relay MUST NOT require restarting
Herdr. Acceptance MUST use non-mutating live requests and MUST NOT exercise
stop/handoff or other disruptive methods against production sessions merely
to prove policy.

#### Scenario: The new relay is activated around existing work

- GIVEN existing Herdr, agent, and session processes with recorded identities
- WHEN only the intended relay configuration is activated
- THEN those protected processes and sessions MUST retain continuity
- AND existing endpoint identities and unrelated host state MUST remain intact
- AND no Herdr restart, key rotation, session replacement, or reboot may be used to complete the change

### Requirement: Per-host live acceptance and truthful blockers r[onix.herdr_iroh.fleet.evidence]

Evidence MUST be recorded independently for `aspen1`, `aspen2`, `aspen3`,
`bonsai`, and `britton-desktop`, distinguishing configured/evaluated/built
state, actual relay activation and observed public service ID, local backend
readiness, and user-owned authorized-client verification. Operator rollout
requires the configured active relay, its actual service endpoint ID,
preserved existing identity/session state, and unchanged inbound firewall
policy. A live backend socket is not required to activate the upstream relay
listener or deliver its ID. Local `ping` readiness MUST be checked only for
existing live sessions; stopped sessions MUST remain stopped and be labeled
backend unavailable. Neither listener readiness nor a local `pong` alone
proves authenticated remote API readiness.

The user owns adding the delivered host IDs to the bot configuration and
performing authorized bot-to-host pings after handoff. Those pings MUST NOT be
operator activation prerequisites or require obtaining the bot's private key.
An observed remote result MAY be recorded later, but MUST NOT be invented.
An unreachable host MUST retain open deployment/ID tasks with evidence-backed
blockers. The change MUST remain active for an offline requested host without
claiming complete fleet deployment or silently omitting it.

#### Scenario: An existing live backend answers locally

- GIVEN an existing live `brittonr` Herdr socket
- WHEN a bounded local non-mutating `ping` returns Herdr's `pong`
- THEN evidence MUST record that host's local backend readiness separately from relay activation and ID
- AND it MUST NOT represent the local result as an authorized bot-to-host ping

#### Scenario: A relay starts while its default backend remains stopped

- GIVEN a stopped default Herdr session and an absent backend socket
- WHEN the upstream relay listener activates and its public service ID is observed
- THEN operator evidence MAY record relay activation/ID delivery complete for that host
- AND it MUST preserve and disclose the stopped backend state
- AND the user's later authorized-client ping MUST remain a separate post-handoff activity

#### Scenario: A requested host is offline

- GIVEN observed management timeouts and no service endpoint ID
- WHEN fleet rollout status is recorded
- THEN that host's deployment and ID tasks MUST remain open
- AND evidence MUST name the observed blockers without guessing causes, endpoint IDs, or results
- AND other hosts' activation, backend readiness, and user-owned verification MUST remain separate
