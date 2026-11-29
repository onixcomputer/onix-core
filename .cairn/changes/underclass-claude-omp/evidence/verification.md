# OMP / Underclass Claude verification

## Provider

`underclass-claude` catalog rows are registered as
`api: anthropic-messages`, with headers:

```text
x-app: cli
User-Agent: claude-cli/2.1.290
anthropic-beta: claude-code-20250219
```

`before_provider_request` prepends
`You are Claude Code, Anthropic's official CLI for Claude.` to the system
prompt for underclass/anthropic-messages requests.

## britton-desktop

- OMP `18.18.6`; `omp models underclass` lists 56 models including
  `claude-fable-5-2`, `claude-opus-5-5`, and `claude-sonnet-5-5`.
- One-shot prompts for all three returned `OK`.
- Live extension: `/nix/store/0zps2m40pyjfjk68cnhn2wkps3dscd4k-omp-underclass-provider`.

## aspen3

- OMP `18.18.6`; the extension is
  `/nix/store/c9xs2x7j4s4a5agm7daifi6dl9zwb11n-omp-underclass-provider`
  with the desktop proxy key read over SSH.
- `underclass-ssh-tunnel` active; tunnel returns the Underclass catalog.
- Isolated-profile `omp models underclass` lists 56 models; a
  `underclass/claude-fable-5-2` prompt returned `OK`.

## britton-air

- System `/nix/store/kzppf9jdp10jnnm5c6rzdxby7ql18m0z-darwin-system-26.11.bb0b90d`.
- OMP `18.18.6`; extension
  `/nix/store/933dk9xdyk21br5m9xa0garbkdzm7gcf-omp-underclass-provider`.
- Provider key command uses `/usr/bin/ssh` (macOS local-network policy blocks
  the Nix store SSH from LaunchAgents) and remote `cat`.
- `org.nix-community.home.underclass-ssh-tunnel` running, PID 48403; local
  `/v1/models` answers `401` without the proxy key, proving the tunnel.
- `omp models underclass` lists 56 models; a `claude-fable-5-2` prompt
  returned `OK`.

## Mesh-LLM

- `mesh-llm-mesh-llm-private-inference` active on britton-desktop and aspen3.
- Loopback chat completions:
  - `opencode-go/beam-free` returned a completion.
  - `Qwen3.8-27B` returned a completion with `x_onix_decode_evidence`.
- The mesh's OpenAI-compatible Underclass gateway does not translate the
  Anthropic Messages surface, so the new Claude models are available to OMP
  only, not on the mesh endpoint.

## Underclass pool

The desktop pool's admin state contains two Claude Code accounts:

```text
claude@robitzs.ch   healthy  max
britton@cproof.ai   cooling  max   (resets in ~10.8h)
```

The Claude catalog contains 15 models, including `claude-fable-5-2`,
`claude-opus-5-5`, `claude-sonnet-5-5`, `claude-sonnet-4-6`, and the
`claude-fable-5`/`claude-opus-4-*` generations.

Direct Underclass `/v1/messages` requests with the Claude Code fingerprint
returned HTTP 200 and `OK` for `claude-fable-5-2`, `claude-opus-5-5`, and
`claude-sonnet-5-5` (36 input / 4 output tokens each, service tier standard).

aspen3 and britton-air use this pool through their SSH tunnels; they do not
run separate Underclass services or store separate Claude credentials.
