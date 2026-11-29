## Why

The pinned `llm-agents` input packages `grok-bot`, xAI's Grok Bot desktop
agent (version 0.77.0, an Electron application from Cursor's download feed).
Aspen3 is brittonr's interactive Niri workstation. It already receives the
shared `llm-client` agents and `omp` through the `llm-agents` Clan module, but
not Grok Bot. The user asked for Grok Bot on Aspen3.

## What Changes

- Add an Aspen3 machine delta, `packages = ["grok-bot"]`, to the shared
  `llm-agents` Clan instance. The list-typed setting concatenates with the
  role-level list, so Aspen3 keeps `pi`, `openspec` and `hermes-agent` and
  gains `grok-bot`. Every other `llm-client` host keeps its current set.
- Take the package from the pinned `llm-agents` input. No flake input, lock
  node, overlay or `allowUnfree` exception is added: llm-agents labels the
  package unfree but marks that license `free = true` for evaluation.

## Impact

- Aspen3 gains one GUI package: the `grok-bot` launcher, its desktop entry and
  icons, and the `grokbot://` and `sand://` sign-in URL handlers. No service,
  secret, firewall, Home Manager or credential change. Sign-in stays
  interactive in the application.
- Declarative only. This change neither deploys Aspen3 nor activates anything
  on it; the app reaches the host with its next `clan machines update aspen3`.

## Affected Specs

- `llm-agents-tools`: Aspen3-only Grok Bot install from the pinned input.
