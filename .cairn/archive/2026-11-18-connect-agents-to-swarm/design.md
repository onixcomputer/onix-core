## Context

The `swarm` skill is installed where OMP, Codex, Claude Code and Antigravity find global skills. Skills load on demand, so an agent consults the swarm only when a task mentions it. The members run OMP (britton-desktop 18.22, aspen3 18.18), Claude Code 2.1 and Codex 0.167; aspen3 also has Antigravity's `~/.gemini/config`. Users already keep their own files at some of the paths the agents read: britton-desktop has `~/.claude/CLAUDE.md`, aspen3 has Codex MCP servers in `~/.codex/config.toml` and an empty `~/.gemini/config/mcp_config.json`.

`iroh-news mcp` opens a session per tool call and holds no connection, so one MCP server per agent session adds no long-lived connections with the machine's key. Five concurrent `swarm-news groups` calls on britton-desktop all succeeded.

## Decisions

1. Put a short rule in front of every session and keep the protocol in the skill. The rule names the trigger (shared repositories, machines, secrets, long builds), the claim and release steps and the safety lines; the skill keeps the details. The same `RULE.md` text feeds every agent.
2. Use each agent's own additive locations and claim no file the user may own:
   - OMP reads rules from `~/.omp/agent/rules/`; `alwaysApply: true` injects the rule, and `agents: [main]` keeps it out of subagents.
   - Claude Code reads user rules from `~/.claude/rules/`, so `~/.claude/CLAUDE.md` stays the user's.
   - Codex reads `/etc/codex/config.toml` as a system layer under the user's file; it sets `developer_instructions` and an `mcp_servers` table, which merges with the user's servers.
   - Antigravity reads `~/.gemini/config/rules/*.md` with `trigger: always_on`.
3. Give sessions the current claims at start through each agent's hook, all running the same `swarm-news-brief`:
   - Codex runs `/etc/codex/hooks.json` as a managed hook, with no trust review; its plain stdout becomes developer context.
   - Claude Code merges hooks from `/etc/claude-code/managed-settings.d/` with every other settings level; it is not on nix-darwin, whose `/etc` cannot reach `/Library`.
   - Antigravity takes `injectSteps` JSON from a named `SessionStart` hook in `~/.gemini/config/hooks.json`.
   - OMP has no command hooks, so an extension starts the brief at `session_start` and returns it from `before_agent_start` for the first prompt of a main session (again after `/clear`), as an agent-attributed hidden message.

   The hooks have no matcher, so they also run on resume, clear, compact and fork.
4. The brief reads the group high-water marks, the last 50 claims and the last three announcements. A claim is open when no `RELEASE` in that window references its message-id. Each call has 5 seconds, so the brief stays inside the 20-second hook limit, and a failure prints one line that names the error. It never exits non-zero.
5. Register the MCP server in all four agents. Codex's sandbox blocks the network for its shell, and MCP servers run outside it. The others gain typed tools beside the CLI. The rule and skill still forbid `read_new`, which moves the machine's shared cursor.
6. Merge into files the agents also write with an idempotent Home Manager step. It sets only its own keys with `jq`, keeps the file mode, leaves invalid JSON alone, and never fails activation. Claude Code rewrites `~/.claude.json` while it runs, so the step adds the server with `claude mcp add --scope user` when `jq` does not find it; `claude mcp get` would start the server to check it. Codex needs no merge, because its system layer carries the server.
7. The agents' files name `/run/current-system/sw/bin/swarm-news` and `swarm-news-brief`, which stay valid across generations and exist on NixOS and nix-darwin.

## Verification Plan

- Build the generated files, the brief, the extension and the Home Manager generation for britton-desktop, and evaluate aspen1, aspen3 and britton-air.
- Run the brief against the live swarm, offline in a network namespace, and against fixtures with released, open and signed claims and a failing server.
- Run the Home Manager step twice in a scratch home with existing, empty and invalid files and the real `claude` CLI.
- Load the OMP extension with `omp -p` and check the reply quotes the brief.
- Overlay the generated `/etc/codex` and `/etc/claude-code` files in a user and mount namespace: `codex mcp list` lists the server, a Codex session records the rule and the brief as developer messages, and Claude Code's debug log shows the managed `SessionStart` hook returning the brief beside the user's own hook.
- After deploying, check the files and merged entries on each member, `codex mcp list` with aspen3's own servers, and a fresh OMP session on britton-desktop that sees the rule and the brief.
