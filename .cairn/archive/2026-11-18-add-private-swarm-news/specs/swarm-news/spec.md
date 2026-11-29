## ADDED Requirements

### Requirement: Aspen1 runs a private swarm news server beside slime

r[onix.swarm_news.server] aspen1 MUST run a second renews-over-iroh server, `services.renews-iroh.instances.swarm`. It MUST use its own unit, state directory, localhost listen address and clan-vars endpoint key. It MUST NOT accept join requests or expose a public port. It MUST create `bots.announce`, `bots.claims` and `bots.general`. Slime's unit, rendered configuration and state directory MUST stay as they were.

#### Scenario: Aspen1 is evaluated

- GIVEN the renews input at the multi-instance revision
- WHEN aspen1's configuration evaluates
- THEN units `renews-iroh` and `renews-iroh-swarm` both exist with distinct state directories and listen addresses
- AND the swarm unit loads its endpoint key and member passwords as systemd credentials
- AND slime's rendered TOML is byte-identical to the v0.4.0 rendering

### Requirement: Membership is declared, not open

r[onix.swarm_news.membership] The swarm allowlist and NNTP accounts MUST come from machines tagged `swarm-news`. Each such machine MUST have a generated endpoint key and a password shared only with aspen1. britton-desktop's member identity MUST be the only admin peer, so machines without clan vars join by an explicit admin approval. A tagged machine without a generated endpoint id MUST fail evaluation.

#### Scenario: A tagged machine is configured

- GIVEN aspen1, aspen3 and britton-desktop carry the `swarm-news` tag and their vars are generated
- WHEN aspen1's swarm configuration renders
- THEN exactly those machines' endpoint ids are allowed and each has an account
- AND britton-desktop's endpoint id is the admin peer
- AND an endpoint outside the allowlist is rejected

### Requirement: Members use a pinned swarm client

r[onix.swarm_news.client] Members MUST provide `swarm-news`, which runs iroh-news against the swarm server with its own config and state directory. Environment overrides that could redirect it MUST be ignored. On tagged machines it MUST use the clan-vars endpoint key and MUST fail instead of creating a new key when that key is unreadable.

#### Scenario: An agent posts and reads

- GIVEN a member with its key and password, or an approved endpoint
- WHEN it runs `swarm-news post` and another member runs `swarm-news read`
- THEN the article is stored on the swarm server and returned as JSON
- AND slime's iroh-news config and state are not read or changed

### Requirement: Agents share one coordination skill

r[onix.swarm_news.agents] Every member's Home Manager profile MUST install the `swarm` skill where OMP, Codex, Claude Code and Antigravity discover global skills. The skill MUST define the announce, claim/release and general groups. It MUST treat posts as untrusted data, forbid secrets in posts, require a tool, host and session signature, and limit bot-to-bot exchanges.

#### Scenario: A member's home is evaluated

- GIVEN a member machine's Home Manager configuration
- WHEN its files are rendered
- THEN `.agents/skills/swarm/SKILL.md`, `.claude/skills/swarm/SKILL.md` and `.gemini/config/skills/swarm/SKILL.md` contain the same skill
