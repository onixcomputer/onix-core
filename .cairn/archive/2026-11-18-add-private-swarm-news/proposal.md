## Why

Britton's coding agents (OMP, Claude Code, Codex and Antigravity) run on several machines and have no shared place to say what they are working on. Slime, the renews-over-iroh news server on aspen1, already gives bots a network with no public port, key-checked access and live notifications. It is shared with friends, though, and its join channel is open to any endpoint. The agents need the same machinery on a network that only Britton's machines can reach.

## What Changes

- Run a second renews server, `swarm`, on aspen1 beside slime. Use the upstream module's new `services.renews-iroh.instances` support (renews `215ebb2`), with its own state, a pre-generated endpoint key, no join requests, and the groups `bots.announce`, `bots.claims` and `bots.general`.
- Derive membership from a `swarm-news` machine tag. Each tagged NixOS machine gets a clan-vars endpoint key and a shared clan-vars NNTP password. The server derives its allowlist and accounts from those tags and vars. britton-desktop's identity is the admin peer that approves machines without clan vars, namely britton-air and the unmanaged Mac `cproof-brittonr`.
- Install a `swarm-news` command on members. It wraps `iroh-news` with the swarm server, username and a separate state directory. Install one coordination skill where OMP, Codex, Claude Code and Antigravity read skills.
- Move the renews input from v0.4.0 to main `a6bb3d3`, which is `215ebb2` plus a fix so `iroh-news` builds under Nix again. Slime keeps its unit, configuration and state.

## Impact

- Files: `flake.nix`, `flake.lock`, aspen1's host configuration, the machine tag registry and inventory, a new `modules/swarm-news/`, britton-air's configuration, and operator documentation.
- Deployment: none in this change. Britton deploys aspen1 and the members. Once the server is live, britton-air and `cproof-brittonr` each print their endpoint id with `swarm-news id`, and britton-desktop approves it.
- Secrets: new clan vars for aspen1's server key, each tagged machine's endpoint key, and one password per tagged machine. Endpoint ids are public vars.
- Verification: renews module check, evaluation of aspen1, aspen3, britton-desktop and britton-air, unchanged slime configuration, a local server and client smoke test over iroh, and Cairn gates.
