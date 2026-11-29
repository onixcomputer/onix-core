## Context

Kiln `7210e049` on main (OnixResearch/kiln#96) adds `kiln-fleet`, a single service that:

- keeps fenced, leased claims in Kiln's implementation store, and refuses a claim that overlaps another claim, a live attempt or a foreign swarm claim;
- serves a Tailscale-authenticated JSON API, a stdio MCP server and client commands;
- dispatches admitted `herdr-interactive` work that permits `interactive_agent` into a herdr session, then follows the agent to a handoff;
- fetches the handed-off commit, exports its tree and admits it through `materialize_candidate` with a herdr candidate receipt;
- mirrors claims to the swarm's `bots.claims` and asks the operator in `bots.general`.

In onix-core:

- The swarm runs on aspen1.
- Agents run as `brittonr` on britton-desktop and aspen3.
- `kiln-web-service` runs on britton-desktop.

## Decisions

1. **Kiln runs as its own account.** The coordinator runs as the system user `kiln-fleet`. Its state directory is mode 0700 and the service runs with umask 0077. Kiln's verifier authority names `brittonr`'s UID as the worker, and capture refuses verifier repositories or scratch space owned by that UID. If Kiln ran as `brittonr`, the agents it dispatches could write its ledger, its verifier repositories and its exports.
2. **Kiln drives herdr through one sudo rule.** The agents' herdr sessions belong to `brittonr`, because agents run with his tools and credentials.
   - `kiln-fleet` may run exactly one store script as `brittonr` without a password. That script sets `HOME`, `XDG_RUNTIME_DIR`, `SSH_AUTH_SOCK`, `SHELL` and `PATH`, then executes the pinned herdr.
   - On britton-desktop the script reaches the session locally. It reaches aspen3's session through the saved herdr machine `aspen3-kiln`.
3. **Kiln fetches commits with a restricted key.** Kiln's ed25519 key comes from vars `kiln-fleet-ssh`. Agent hosts authorize it for `brittonr` only with `restrict` and a forced command, which runs `git-upload-pack` and only for paths under `~/.local/state/kiln-fleet/worktrees`. Kiln keeps its own `known_hosts` with `accept-new`.
4. **Dispatched agents get their own herdr session.** The unit `herdr-kiln` runs the session `kiln`, so dispatched agents stay out of the operator's layout. Restarting herdr stops every pane, so the unit sets `restartIfChanged = false`, and a switch never kills a dispatched agent.
5. **The API stays inside the tailnet.**
   - It listens on `127.0.0.1:8095` and on britton-desktop's tailnet address. The firewall opens 8095 only on `tailscale0`.
   - Kiln names a tailnet peer by its Tailscale node name, using `tailscale whois`, through the table in `lib.nix`.
   - Only the coordinator may answer decisions or cancel attempts.
6. **Kiln posts with its own swarm account.**
   - The account `kiln` has its own endpoint key (`swarm-news-identity-kiln`) and NNTP password (`swarm-news-password-kiln`). The server enrolls it from vars, like a member, through `serviceAccounts`.
   - Kiln's `From` is `kiln on britton-desktop <kiln@swarm.local>`. Kiln's configuration contract requires an address that differs from every machine's.
7. **Members register the `kiln` MCP server.**
   - The `swarm-news` tag imports `modules/kiln-fleet/client.nix`.
   - The client adds `kiln` through `onix.swarmNews.agentMcpServers`. The swarm client then registers it beside `swarm-news`, in the same additive locations, for all four agents.
   - The command is `/run/current-system/sw/bin/kiln-fleet`, so the agents' own files survive new generations.
8. **The fleet has its own input.** `kiln-fleet` pins Kiln main from the Radicle seed, with `octet` following `tigerstyle`. It is separate from `kiln`, so kiln-web-service, the canary and the implementation guests keep their qualified pins.
9. **Verification and publication stay unset.**
   - Cairn work needs an authoritative Cairn verification contract in its profile.
   - Kiln verifies only through `kiln-web-service verify-implementation` with a CI service profile.
   - The enrolled repositories have neither, so dispatch ends at an admitted candidate handoff.
10. **The first live dispatch uses a sandbox repository.** `brittonr/kiln-fleet-sandbox` has a checkout at `~/git/kiln-fleet-sandbox` on both agent hosts. Its Cairn change `greet-by-name` is a task whose result is easy to check.

## Risks

- The sudo rule makes `kiln-fleet` as powerful as `brittonr`, because herdr panes run his shell. Kiln needs that power to start his agents. The account has no login shell, and only the coordinator runs as it.
- Dispatched agents keep `brittonr`'s network access and credentials, which the plan records as `interactive_worktree` isolation. Kiln admits such plans only for work that permits `interactive_agent`. Capture checks the commit independently. Nothing proves an agent's honesty.
- `herdr-kiln` does not follow herdr updates. Restart it by hand once no attempt is running.

## Verification

- Evaluate and build aspen1, aspen3 and britton-desktop.
- Run `kiln-fleet check-config` on the generated configuration.
- Compare the real herdr's JSON for every command the adapter runs.
- Deploy, then check the units, the API from loopback and from aspen3, and the MCP registration in the agents' files.
- Dispatch the sandbox task to OMP and follow it through handoff and capture.
