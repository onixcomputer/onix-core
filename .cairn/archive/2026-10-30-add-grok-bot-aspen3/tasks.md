## Phase 1: Implement

- [x] [serial] Add the Aspen3 `packages = ["grok-bot"]` machine delta to the shared `llm-agents` instance, keeping the role-level list unchanged. r[onix.llm_agents.grok_bot.scope] r[onix.llm_agents.grok_bot.source]

## Phase 2: Verify

- [x] [serial] Evaluate every `llm-client` machine's package list: `grok-bot` only on Aspen3, with Aspen3's shared agents intact. r[onix.llm_agents.grok_bot.scope.aspen3] r[onix.llm_agents.grok_bot.scope.unselected]
- [x] [serial] Match Aspen3's `grok-bot` output path to the pinned input's package without touching `flake.nix` or `flake.lock`. r[onix.llm_agents.grok_bot.source.single]
- [x] [serial] Build that package, inspect its launcher, desktop entry and icons, and start it under Xvfb and headless Weston with an isolated home. r[onix.llm_agents.grok_bot.launch] r[onix.llm_agents.grok_bot.launch.display]
- [x] [serial] Evaluate Aspen3's system toplevel and pass the native Cairn gates and validation. r[onix.llm_agents.grok_bot.scope]

## Evidence

- Scope, source path, launch and toplevel results are recorded under
  Verification in `design.md`.
- Declarative only: Aspen3 was not deployed and no remote generation was
  activated.
