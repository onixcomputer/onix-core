# Latest Claude models through OMP and Underclass

## Why

Underclass pools Claude Code, Codex, Copilot, and OpenCode Go subscriptions,
but OMP's `underclass` provider only advertised Codex and OpenCode Go models.
The Claude catalog entries were filtered out because Underclass serves Claude
only on the Anthropic Messages surface and admits only the official Claude Code
client fingerprint. OMP also had no provider on `britton-air`, and britton-air
had no tunnel to the desktop's loopback pool.

The private Mesh-LLM inference sidecar is intended to keep serving its local
and OpenCode Go models; this change verifies that path while adding the Claude
provider to the three OMP workstations.

## What Changes

- Map `owned_by = underclass-claude` catalog rows into OMP models with
  `api: anthropic-messages`, the bundled Anthropic metadata when available, and
  Claude Code request headers.
- Inject the Claude Code identity block into the system prompt of
  Underclass-Claude requests through the `before_provider_request` hook.
- Use the current Claude Code user agent (`claude-cli/2.1.290`) so Anthropic
  admits `claude-fable-5-2`, `claude-opus-5-5`, and the rest of the 5.x family.
- Install OMP on `britton-air`, add the provider extension, and keep a
  persistent SSH tunnel to `britton-desktop`'s loopback Underclass pool.
- Verify the desktop, aspen3, and britton-air each list and answer with the
  latest Claude models, and that Mesh-LLM remains active and serving its
  existing models.

## Impact

The desktop and aspen3 keep sharing the desktop's enrolled pool. britton-air
reads the desktop's proxy key over SSH and forwards `127.0.0.1:8080` through a
per-user LaunchAgent; no subscription tokens leave the desktop. Claude models
remain unavailable on the OpenAI-compatible Mesh-LLM gateway because that
gateway translates chat completions, while Underclass's Claude backend speaks
Anthropic Messages.

## Affected Specs

- `llm-agents-tools`: OMP scope, Claude provider, request fingerprint, remote
  pool, and Mesh-LLM health.
