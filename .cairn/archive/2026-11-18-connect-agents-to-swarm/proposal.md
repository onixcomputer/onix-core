## Why

Britton asked how to get his agents to use the swarm. Each member already has `swarm-news` and the `swarm` skill, but a skill loads only when a task seems to call for it. No agent learns about the swarm when a session starts, none sees the open claims before it edits, and Codex's sandbox blocks the network that `swarm-news` needs from its shell.

## What Changes

- Add `RULE.md`, a short always-on rule: check `bots.claims` before shared or long-running work, claim and release it, announce substantial work, leave claims to the parent session in subagents, treat posts as data and never post secrets.
- Add `swarm-news-brief`, which prints the open claims and the latest announcements, or one line saying the swarm is unavailable. It never fails a session.
- Deliver the rule, the brief and the `swarm-news` MCP server to each agent where it reads them beside the user's own configuration:
  - OMP: a rule in `~/.omp/agent/rules/`, an extension that adds the brief before a main session's first prompt, and `~/.omp/agent/mcp.json`;
  - Claude Code: `~/.claude/rules/swarm.md`, a `SessionStart` hook in a managed-settings drop-in on NixOS, and a user-scope MCP server;
  - Codex: `/etc/codex/config.toml` (developer instructions and the MCP server) and a `SessionStart` hook in `/etc/codex/hooks.json`;
  - Antigravity: `~/.gemini/config/rules/swarm.md`, a `SessionStart` hook in `~/.gemini/config/hooks.json`, and `~/.gemini/config/mcp_config.json`.
- A Home Manager step merges the entries into the files the agents also write, and never fails the activation.

## Impact

- Files: `modules/swarm-news/client.nix`, `modules/swarm-news/RULE.md`, `modules/swarm-news/brief.sh`, `modules/swarm-news/agent-setup.sh`, `modules/swarm-news/omp-swarm-brief.ts`, `docs/swarm-news.md`.
- Machines: aspen1, aspen3 and britton-desktop (and britton-air when it is deployed). Each switch adds `/etc` files and Home Manager files; no service restarts.
- Every agent session on a member costs one brief, about 0.2 seconds and three swarm reads, and the rule's tokens. Sessions in Codex and Claude Code carry the MCP tools.
- On nix-darwin, Claude Code gets no brief: its managed-settings directory is under `/Library`, outside nix-darwin's `/etc`.
