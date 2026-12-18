# Zero-Nix Mantle package set for AI coding agents and local wrapper utilities.
#
# Usage (no Nix required):
#   mantle --nix-compat build onixos/packages/llm-agents/antigravity-cli.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/antigravity-hub.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/claude-code.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/codex.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/omp.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/agy-second.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/antigravity-second.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/agy-rex-osc7501-setup.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/claude-rex-osc7501-setup.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/codex-rex-osc7501-setup.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/gemini-rex-osc7501-setup.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/rex-osc7501-hook.ncl
let _wrappers = import "wrappers.ncl" in
{
  versions = import "versions.ncl",
  wrappers = _wrappers,
  "antigravity-cli" = import "antigravity-cli.ncl",
  "antigravity-hub" = import "antigravity-hub.ncl",
  "claude-code" = import "claude-code.ncl",
  codex = import "codex.ncl",
  omp = import "omp.ncl",
  "agy-second" = _wrappers."agy-second",
  "antigravity-second" = _wrappers."antigravity-second",
  "agy-rex-osc7501-setup" = _wrappers."agy-rex-osc7501-setup",
  "claude-rex-osc7501-setup" = _wrappers."claude-rex-osc7501-setup",
  "codex-rex-osc7501-setup" = _wrappers."codex-rex-osc7501-setup",
  "gemini-rex-osc7501-setup" = _wrappers."gemini-rex-osc7501-setup",
  "rex-osc7501-hook" = _wrappers."rex-osc7501-hook",
}
