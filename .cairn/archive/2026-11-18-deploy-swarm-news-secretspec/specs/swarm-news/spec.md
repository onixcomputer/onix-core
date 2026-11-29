## MODIFIED Requirements

### Requirement: Aspen1 runs a private swarm news server beside slime

r[onix.swarm_news.server] aspen1 MUST run a second renews-over-iroh server, `services.renews-iroh.instances.swarm`. It MUST use its own unit, state directory, localhost listen address and clan-vars endpoint key. It MUST NOT accept join requests or expose a public port. It MUST create `bots.announce`, `bots.claims` and `bots.general`. Slime's unit, rendered configuration and state directory MUST stay as they were.

#### Scenario: Aspen1 is evaluated

- GIVEN the renews input at `e26fa8f`, which adds SecretSpec support and valid multi-entry peer lists
- WHEN aspen1's configuration evaluates
- THEN units `renews-iroh` and `renews-iroh-swarm` both exist with distinct state directories and listen addresses
- AND the swarm unit loads its endpoint key and member passwords as systemd credentials
- AND slime's rendered TOML is byte-identical to the v0.4.0 rendering

#### Scenario: Aspen1 is deployed

- GIVEN aspen1 switched to a configuration with the swarm instance
- WHEN both units have started
- THEN slime keeps its endpoint id and answers its existing bots
- AND tagged members can post to and read the swarm groups
