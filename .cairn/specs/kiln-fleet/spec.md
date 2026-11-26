# Kiln Fleet Specification

## Purpose

Run Kiln's fleet orchestration for Britton's machines: britton-desktop coordinates claims and dispatch, britton-desktop and aspen3 host the agents Kiln starts through herdr, and every swarm member's agents claim through Kiln.

## Requirements

### Requirement: britton-desktop runs Kiln's fleet coordinator apart from the agents

r[onix.kiln_fleet.coordinator] britton-desktop MUST run `kiln-fleet run` from the pinned `kiln-fleet` input.

- It MUST run as the system account `kiln-fleet`. Its ledger, fleet state, verifier repositories, scratch space and candidate exports MUST live in a state directory that only that account can read.
- Its verifier authority MUST name the agents' account as the worker.
- The API MUST listen only on loopback and britton-desktop's tailnet address. Only the `tailscale0` interface may open the API port.
- It MUST map tailnet peers to machine labels by Tailscale node name. Only britton-desktop may answer decisions or cancel attempts.
- `kiln-fleet check-config` MUST accept the generated configuration before the service starts.

#### Scenario: The coordinator is deployed

- GIVEN britton-desktop's configuration with the fleet vars generated
- WHEN it is built and activated
- THEN `kiln-fleet.service` runs as `kiln-fleet` with `/var/lib/kiln-fleet` at mode 0700
- AND `kiln-fleet claims` answers on `127.0.0.1:8095`
- AND a request from aspen3 over the tailnet is attributed to `aspen3`

### Requirement: Agent hosts run a dispatch session that Kiln can drive and fetch from

r[onix.kiln_fleet.agent_hosts] britton-desktop and aspen3 MUST run the headless herdr session `kiln` as the agents' account.

- A switch MUST NOT restart that session.
- The coordinator MUST control herdr only through one passwordless sudo rule, which runs one fixed script as the agents' account.
- Each agent host MUST authorize Kiln's key only through a forced command. That command MUST serve `git-upload-pack` only for paths under the host's Kiln worktree root and MUST refuse every other request.

#### Scenario: Kiln fetches a handed-off commit

- GIVEN a dispatched agent's worktree under `~/.local/state/kiln-fleet/worktrees` on an agent host
- WHEN Kiln fetches the attempt branch over ssh with its key
- THEN the fetch succeeds
- AND the same key cannot run a shell or fetch a path outside the worktree root

### Requirement: Swarm members claim through Kiln

r[onix.kiln_fleet.clients] Every NixOS `swarm-news` member MUST install `kiln-fleet` with `KILN_FLEET_SERVER` pointing at the coordinator. It MUST register the `kiln` stdio MCP server, through a stable command path, wherever it registers `swarm-news` for OMP, Claude Code, Codex and Antigravity.

#### Scenario: An agent on aspen3 claims a scope

- GIVEN an agent on aspen3
- WHEN it calls `kiln_claim` or `kiln-fleet claim` for a scope that no open claim overlaps
- THEN Kiln records the claim with host `aspen3`
- AND Kiln posts the `CLAIM` to `bots.claims` from its own account
- AND a second, overlapping claim by another agent is refused, and the refusal names the holder

### Requirement: Kiln dispatches admitted work to interactive agents

r[onix.kiln_fleet.dispatch] For enrolled repositories, Kiln MUST dispatch admitted work only when that work permits `interactive_agent`, has an exact Git base, and overlaps no open claim. The work MUST go to a free OMP slot on an agent host with a checkout of the repository. The agent MUST get its own worktree and branch. Kiln MUST admit the agent's handoff only after fetching the commit and checking that it descends from the base.

#### Scenario: The sandbox task is dispatched

- GIVEN the sandbox Cairn change `greet-by-name`, admitted under a policy that permits `write_source` and `interactive_agent`
- WHEN Kiln's dispatch loop runs
- THEN an OMP agent starts in the `kiln` session on branch `kiln/impl-<work>-<attempt>`
- AND, after the agent hands off its commit, Kiln records an admitted candidate handoff for that attempt
