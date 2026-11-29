## Why

The user holds OpenCode Go subscriptions and uses them directly from OMP (`opencode-go/**`), but the britton-desktop Underclass pool, which OMP on britton-desktop and aspen3 and the private Mesh-LLM network already use, cannot hold them. Upstream Underclass (locked `c58a9728`, and `main` at `d7a0ccf2`) has only Codex, Copilot and Claude Code backends. OpenCode Go accounts are Console API keys rather than OAuth grants, their gateway serves upstream model ids that Codex also serves (`gpt-6-luna`, `gpt-5.6-luna`), and a spent allowance refuses paid models while the free models keep working. The mesh gateway advertises only Codex models and translates every request to the Responses API.

## What Changes

- Carry an upstream-style Underclass commit, `pkgs/underclass/opencode-go-backend.patch`, that adds an `opencode-go` backend. Accounts are Console API keys validated against the gateway's usage API. Models are cataloged as `opencode-go/<id>` so no existing Codex model changes hands. Requests go to `https://opencode.ai/inference/go/openai/v1/...` with the pooled key, Underclass's own user agent and the sticky key as `x-opencode-session`. 429 and 402 cool only the refused model on that account. The admin UI and `utop` show the 5-hour, weekly and monthly allowance windows. The commit carries its ADR, unit, end-to-end and property tests, and README changes.
- Build that package as `pkgs/underclass`, export it from `flake-outputs/tools.nix`, and run it as `services.underclass.package` wherever the llm-agents module runs the pool.
- Teach the managed OMP `underclass` provider to advertise the pool's OpenCode Go entries as `underclass/opencode-go/<id>`, using each model's native OpenAI API where OMP's bundled catalog names one and Chat Completions otherwise.
- Extend onixpkgs' `underclass-mesh-gateway` to advertise the pool's `opencode-go/` models and forward their chat completions as they are, one streamed event per HTTP chunk, so remote mesh peers can use them.
- Activate both on britton-desktop and enroll the user's valid OpenCode Go keys in the desktop pool through the admin API.
- Deploy britton-desktop's working tree as a NixOS generation, repairing the build breakages its pending nixpkgs update introduced, and retire the runtime overrides.
- Deploy aspen3 from the same tree so Home Manager owns its provider link. Restart the open OMP sessions that still run the old provider once each is idle, resuming the same conversation.

## Impact

- **Files**: `pkgs/underclass/`, `flake-outputs/tools.nix`, `modules/llm-agents/underclass.nix`, `modules/llm-agents/underclass.ts`, `modules/llm-agents/schema.ncl`, `flake.lock` (the `onixpkgs` input only), `AGENTS.md` and this change; onixpkgs `pkgs/underclass-mesh-gateway/`. The deployment's build repairs touch `pkgs/tt-metal-fetch-queue-diagnostics.patch`, `pkgs/tenstorrent-compat/` and `inventory/tags/common/`.
- **Testing**: the upstream suite (unit, end-to-end and Hegel property tests) on the patched source, the gateway's tests, the Nix package builds, britton-desktop and aspen3 evaluation, an isolated instance against the real gateway with the user's keys, OMP discovery and inference through the desktop pool, and discovery and inference from a remote mesh peer.
- **Not changed**: mesh peers spend OpenCode Go allowances only through models they name explicitly; nothing routes Codex or local model ids to them. Upstream `main` conflicts with the patch in the admin UI and API; moving the `underclass` input needs a rebase.
