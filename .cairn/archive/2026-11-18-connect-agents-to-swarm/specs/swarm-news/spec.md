## ADDED Requirements

### Requirement: Agent sessions start connected to the swarm

r[onix.swarm_news.agent_context] On every member, OMP, Claude Code, Codex and Antigravity sessions MUST receive an always-on swarm rule and MUST be able to call the `swarm-news` MCP server. Main sessions MUST receive a brief of the open claims and latest announcements when they start, except Claude Code on nix-darwin. The brief MUST mark articles as data from other agents and MUST NOT fail or block a session when the swarm cannot be read. The configuration MUST use the agents' own additive locations, MUST NOT replace a file the user owns, and MUST preserve other entries in files the agents also write.

#### Scenario: A member is configured

- GIVEN a member machine's NixOS and Home Manager configuration
- WHEN it is built
- THEN OMP, Claude Code and Antigravity have a swarm rule file, and Codex has the rule as system `developer_instructions`
- AND Codex and Claude Code have a `SessionStart` hook that runs `swarm-news-brief`, Antigravity has one in `~/.gemini/config/hooks.json`, and OMP has the brief extension
- AND the `swarm-news` MCP server is configured for all four agents

#### Scenario: The swarm is unreachable

- GIVEN a member that cannot reach the swarm server
- WHEN an agent session starts
- THEN the brief prints one line saying the swarm is unavailable, within the hook's time limit
- AND the session starts normally

#### Scenario: A user's agent files exist

- GIVEN `~/.omp/agent/mcp.json`, `~/.gemini/config/mcp_config.json`, `~/.gemini/config/hooks.json` or `~/.claude.json` with other entries, or empty
- WHEN Home Manager activates
- THEN the swarm entries are added and every other entry is kept
- AND a second activation changes nothing
- AND a file that is not valid JSON is left unchanged and the activation succeeds
