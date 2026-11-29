## Why

The bot needs authenticated remote access to the existing Herdr workspaces on
`aspen1`, `aspen2`, `aspen3`, `bonsai`, and `britton-desktop`. Herdr remains a
local terminal workspace; the relay must not restart it or interrupt its agents
or sessions. Installing or evaluating a relay alone does not establish that a
live Herdr socket is usable remotely.

## What Changes

- Add the `github:brittonr/herdr-iroh` flake input with its `nixpkgs` input
  following the root `nixpkgs`, and use its upstream NixOS module.
- Import one shared `inventory/tags/common/herdr-iroh.nix` configuration in
  each of the five NixOS machine configurations.
- Run `herdr-iroh.service` as `brittonr`, the intended Herdr socket owner,
  selecting the socket from observed session configuration. The listener may
  start without a socket when the existing default session is stopped.
- Authorize the supplied bot endpoint
  `8f9a3e1c7b464c60cce5bccf653b043ff444c2fa524828a2f7a66d0495153311`
  as `allowedPeers.britton-grok.endpointId`, retaining the upstream default
  `full` policy. All Herdr methods are allowed except upstream's always-denied
  `server.stop` and `server.live_handoff`; this is not a read-only policy.
- Keep outbound relay support enabled and make no inbound firewall changes.
- Persist each host's service-owned endpoint key and ticket under
  `/var/lib/herdr-iroh`, outside the Nix store; preserve any existing identity.
- Track configuration/build state, relay activation and public ID, local
  backend readiness, and blockers separately for every host. The user will
  add host IDs and perform authorized bot pings after handoff; those are not
  operator activation prerequisites.
- Repair full-system build blockers at the operator's explicit choice, retaining
  the admitted Qwen package and its enforced assertion. Update the stale
  Tenstorrent input to the published source that reproduces that derivation;
  retain required Hermes dependency metadata relaxation for the pinned version.
- Include the priority Slime request in Aspen1's switch: set
  `services.renews-iroh.groupPrefixes = [ "" ];` while preserving the three
  zero quotas, authentication, and group-name validation. Do not create
  `alt.bots`, post messages, or expose account credentials.

## Impact

The change adds an authenticated, potentially mutating remote interface to each
selected existing Herdr socket. It does not rotate keys, restart or replace
Herdr, create replacement sessions, or disrupt agents. The operator explicitly
approved root-cause full-system build repairs; unrelated runtime/service repairs
remain outside scope. Public peer configuration may be store-backed; secret key
material must never enter the repository, generated Nix configuration, logs,
or store. There are no requested inbound ports or firewall exceptions.

Aspen1, Aspen2, Aspen3, and britton-desktop now have active relay listeners
and independently observed service-owned public IDs. Aspen1/Aspen2 default
Herdr sessions remain stopped; Aspen3/desktop retain their existing backends.
Unsafe initial artifacts were rejected rather than deployed. Corrected full
generations preserve the accepted input graph, supported pre-switch checks,
SOPS contracts, protected processes, and the admitted Qwen process/package.
Bonsai remains offline on the declared management route; the possible Darwin
installation remains unreachable and unobserved. The change stays active for
those access-blocked items. Authorized bot pings remain user-owned post-handoff.

## Affected Specs

- `herdr-iroh-fleet`: new capability for the five-host relay, authorization,
  identity preservation, non-disruptive deployment, and evidence requirements.
- The accepted `workstation-tools` Herdr installation/profile requirements
  remain unchanged. This change does not replace Herdr packaging or its user
  configuration.
- `tenstorrent-vllm-serving`: reproduce the existing admitted Qwen derivation
  without disabling or replacing its admission assertion.
- `renews-iroh`: permit all syntactically valid group namespaces on Aspen1,
  preserving disabled quotas and existing authentication/name validation.
