## Baseline

`britton-desktop` runs a local Underclass pool (`127.0.0.1:8080`) with one
healthy Claude Code `max` account and one cooling account. Its `/v1/models`
catalog contains `underclass-claude` rows (`claude-fable-5-2`,
`claude-opus-5-5`, `claude-sonnet-5-5`, …). The Anthropic `/v1/messages`
surface serves those models when the request carries `x-app: cli`, a
`claude-cli/` user agent, the `claude-code-20250219` beta, and a system block
starting with the Claude Code identity. `claude-sonnet-5-5` works with a
`claude-cli/1.0.0` agent; `claude-fable-5-2` and `claude-opus-5-5` require
Claude Code 2.1.290 or newer.

OMP's `underclass` provider used the OpenAI Responses surface and returned only
`underclass-codex` and `underclass-opencode-go` rows. aspen3 uses
`britton-desktop`'s pool through an SSH tunnel; britton-air had neither OMP nor
the tunnel.

## Decisions

- Add `claudeModel()` to the Underclass extension: `api: anthropic-messages`,
  catalog context/output limits, bundled Anthropic metadata when the pinned OMP
  knows the id, and model headers `x-app: cli`,
  `User-Agent: claude-cli/2.1.290`, `anthropic-beta: claude-code-20250219`.
- Prepend the identity block
  `You are Claude Code, Anthropic's official CLI for Claude.` to
  `payload.system` in `before_provider_request` for
  `provider = underclass` with `api = anthropic-messages`. Underclass accepts a
  system string or blocks; the hook handles both.
- Keep the provider's existing `openai-responses` base for Codex and the
  model-level `openai-completions`/`openai-responses` overrides for OpenCode Go.
  The Underclass proxy accepts either `Authorization: Bearer` or `x-api-key`.
- On britton-air, install `omp` from the pinned llm-agents input, install the
  same extension with a provider that reads the desktop's proxy key over SSH,
  and run a per-user LaunchAgent forwarding `127.0.0.1:8080` to
  `britton-desktop`. The desktop's Underclass pool and tokens stay local.
- Deployment: build the two Linux extension store paths and repoint the live
  OMP extension symlinks; rebuild britton-air's Darwin system and activate it.
  No subscription credential is copied to any machine.

## Verification

- Desktop and aspen3: `omp models underclass` lists `claude-*` rows; one-shot
  prompts with `underclass/claude-fable-5-2`, `claude-opus-5-5`, and
  `claude-sonnet-5-5` return text.
- britton-air: the tunnel agent is running, `omp models` lists Claude, and a
  one-shot prompt with `underclass/claude-fable-5-2` returns text.
- Mesh-LLM: `mesh-llm-mesh-llm-private-inference` is active on the desktop and
  aspen3; a chat completion for `opencode-go/beam-free` and `Qwen3.8-27B`
  succeeds on the desktop.

## Completion State

In progress.

## Verification Results

- Desktop OMP 18.18.6 lists 56 `underclass` models; `claude-fable-5-2`,
  `claude-opus-5-5`, and `claude-sonnet-5-5` prompts returned `OK`.
- aspen3 OMP 18.18.6 lists the same catalog in an isolated profile; a
  `claude-fable-5-2` prompt returned `OK` over its SSH tunnel.
- britton-air system `/nix/store/kzppf9jdp10jnnm5c6rzdxby7ql18m0z-darwin-system-26.11.bb0b90d`
  runs OMP 18.18.6 with the Claude extension and a running
  `underclass-ssh-tunnel` LaunchAgent; `claude-fable-5-2` returned `OK`.
- macOS blocks the Nix store OpenSSH from reaching the LAN in a LaunchAgent;
  the tunnel and provider use `/usr/bin/ssh`. The desktop is addressed by its
  LAN IP with `britton-desktop.local` as the host-key alias because mDNS is
  unreliable from launchd.
- Mesh-LLM remains active on the desktop and aspen3; chat completions for
  `opencode-go/beam-free` and `Qwen3.8-27B` succeed. The mesh's OpenAI gateway
  does not translate the Anthropic surface, so Claude stays OMP-only.

## Persistence Notes

- britton-air is fully Nix-managed: OMP, the extension and the tunnel come from
  its activated system generation.
- aspen3's live extension symlink points at the new provider; the system
  generation rebuild was queued behind unrelated builds and was left for the
  next deploy. The working tree carries the module change, so that deploy
  installs the same extension through Home Manager.
- The desktop's live extension symlink is manual because its Home Manager
  activation still stops at the pre-existing meshtop foreign link; the module
  change is in the working tree for the next successful activation.
