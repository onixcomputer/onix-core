## Phase 1: Configuration

- [x] [serial] Write `RULE.md` and `swarm-news-brief`, and deliver the rule, the brief and the MCP server to OMP, Claude Code, Codex and Antigravity from `client.nix`, with the Home Manager merge step and the OMP extension. r[onix.swarm_news.agent_context]
- [x] [serial] Document the per-agent locations in `docs/swarm-news.md`. r[onix.swarm_news.agent_context]

## Phase 2: Verify

- [x] [serial] Build britton-desktop's generated files, brief, extension and Home Manager generation. Test the brief live, offline and with fixtures, the merge step in a scratch home, the OMP extension with `omp -p`, and Codex and Claude Code against the overlaid `/etc` files. r[onix.swarm_news.agent_context]
- [x] [serial] Build aspen1, aspen3 and britton-desktop and evaluate britton-air. r[onix.swarm_news.agent_context]

## Phase 3: Deploy

- [x] [serial] Claim the deploy in `bots.claims`, deploy britton-desktop, aspen3 and aspen1, check each member's files, merged entries and `codex mcp list`, and check a fresh OMP session on britton-desktop. Release the claim and announce the change. r[onix.swarm_news.agent_context]
- [x] [serial] Merge the requirement into `.cairn/specs/swarm-news/spec.md`, validate and archive. r[onix.swarm_news.agent_context]
