## Phase 1: Configuration

- [x] [serial] Enroll Kiln's swarm service account on aspen1 and generate its endpoint key, password and Kiln's ssh key. r[onix.swarm_news.membership] r[onix.kiln_fleet.coordinator]
- [x] [serial] Add `modules/kiln-fleet`: the coordinator on britton-desktop, the `kiln` herdr session and restricted fetch key on britton-desktop and aspen3, the member client with the `kiln` MCP server, and the swarm skill, rule and brief that claim through Kiln. r[onix.kiln_fleet.coordinator] r[onix.kiln_fleet.agent_hosts] r[onix.kiln_fleet.clients] r[onix.swarm_news.agents] r[onix.swarm_news.agent_context]
- [x] [serial] Pin Kiln `7210e049` as the `kiln-fleet` input and import the client on swarm members. r[onix.kiln_fleet.clients]

## Phase 2: Verify and deploy

- [x] [serial] Evaluate and build aspen1, aspen3 and britton-desktop, run `kiln-fleet check-config` on the generated configuration and compare herdr's real responses with the adapter. r[onix.kiln_fleet.coordinator] r[onix.kiln_fleet.agent_hosts]
- [x] [serial] Deploy aspen1, aspen3 and britton-desktop, then check the units, the API from loopback and aspen3, Kiln's restricted fetch and the agents' MCP registration. r[onix.kiln_fleet.coordinator] r[onix.kiln_fleet.agent_hosts] r[onix.kiln_fleet.clients] r[onix.swarm_news.agent_context]
- [x] [serial] Admit the sandbox `greet-by-name` task, dispatch it to OMP, and follow it through handoff and capture. r[onix.kiln_fleet.dispatch]

## Phase 3: Close out

- [x] [serial] Record verification, document operations, merge the spec deltas, validate and archive. r[onix.kiln_fleet.dispatch]
