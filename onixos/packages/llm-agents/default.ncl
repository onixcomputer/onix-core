# Zero-Nix Mantle package set for AI coding agents.
#
# Usage (no Nix required):
#   mantle --nix-compat build onixos/packages/llm-agents/antigravity-cli.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/antigravity-hub.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/claude-code.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/codex.ncl
#   mantle --nix-compat build onixos/packages/llm-agents/omp.ncl
{
  versions = import "versions.ncl",
  "antigravity-cli" = import "antigravity-cli.ncl",
  "antigravity-hub" = import "antigravity-hub.ncl",
  "claude-code" = import "claude-code.ncl",
  codex = import "codex.ncl",
  omp = import "omp.ncl",
}
