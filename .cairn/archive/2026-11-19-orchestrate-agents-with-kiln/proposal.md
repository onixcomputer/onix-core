## Why

The swarm gives Britton's agents a place to post claims, but nothing enforces them. Two agents can claim overlapping scopes, a claim never expires, and nobody hands out work. Kiln already owns implementation work, attempts and verification. Kiln main adds `kiln-fleet` (OnixResearch/kiln#96). It is the claim authority for interactive agents, and it dispatches admitted work to them through herdr.

## What Changes

- Pin Kiln `7210e049` as a new `kiln-fleet` input. That revision is the fleet code on Kiln main; main `8f3cc39f` adds only its archived Cairn record. The existing `kiln`, `kiln-canary` and `kiln-ci-legacy` pins stay where they are.
- On britton-desktop, run the coordinator `kiln-fleet run` as its own `kiln-fleet` account:
  - its ledger, verifier repositories and candidate exports live in `/var/lib/kiln-fleet`;
  - its API listens on loopback and the tailnet;
  - one sudo rule lets it drive herdr as `brittonr`;
  - it fetches agent commits with its own ssh key;
  - it posts to the swarm with its own account, `kiln`.
- On britton-desktop and aspen3, run a headless herdr session `kiln` as `brittonr` for dispatched agents. A switch leaves it running. Kiln's key is accepted only for `git-upload-pack` under the Kiln worktree root.
- On every NixOS swarm member, install `kiln-fleet` with `KILN_FLEET_SERVER` set, and register the `kiln` MCP server with OMP, Claude Code, Codex and Antigravity. The swarm skill and rule tell agents to claim through Kiln. Posting a claim to the swarm directly becomes the fallback when Kiln is unreachable.
- On aspen1, enroll Kiln's swarm account from vars.
- Enroll the sandbox repository `brittonr/kiln-fleet-sandbox` for the first live dispatch.

## Impact

- Files:
  - `flake.nix`, and `flake.lock` for the new input only;
  - `modules/kiln-fleet/`;
  - `modules/swarm-news/`: server service accounts, the client MCP option, skill, rule and brief;
  - `inventory/tags/swarm-news.nix`;
  - the britton-desktop and aspen3 configurations;
  - `docs/kiln-fleet.md`.
- Secrets: vars `kiln-fleet-ssh` and `swarm-news-identity-kiln` on britton-desktop, and `swarm-news-password-kiln`, shared with aspen1.
- Deployment: aspen1, aspen3 and britton-desktop.
- Out of scope:
  - Kiln's independent verification and publication. `verify_argv` and `publish_argv` stay unset until a repository has a Cairn verification contract, a CI service profile and a publication profile.
  - britton-air.
