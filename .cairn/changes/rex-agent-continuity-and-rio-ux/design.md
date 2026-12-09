## Context

Rex is the fleet's persistent terminal multiplexer; Niri + Noctalia + Kitty/Rio are the desktop frontend; `agy`, `omp`, `claude`, `codex` are interactive agents running inside Rex blocks.

## Decisions

### Decision: Rex remains sole multiplexer; Rio runs in `Plain` mode
Configure Rio with `navigation.mode = "Plain"` so Rio tabs/splits never compete with Rex's server-side splits, while still gaining Rio's `wgpu` renderer, RetroArch shader readiness, custom regex Hints, and prompt jumping.

### Decision: Quiesced per-conversation transfer instead of live Syncthing for `agy`
`~/.gemini/antigravity-cli/conversation_summaries.db` is a live SQLite WAL database; blind Syncthing risks corruption. `rex-niri pour --migrate` quiesces the source agent and streams only `.gemini/antigravity-cli/{conversations/<uuid>.pb,brain/<uuid>/,annotations/<uuid>.pbtxt}` via validated `tar`/`ssh`.

### Decision: Deterministic host-accent palette across Niri and Noctalia
Map each fleet host (`britton-desktop`, `aspen3`, `aspen1`, `aspen2`, `britton-air`, `instantfill-vm`) to one fixed accent color across Niri `window-rule` focus rings and Noctalia `rex-fleet` badges so host identity is unmistakable before running deploys or destructive git ops.

## Risks / Trade-offs

- `britton-desktop` currently has local diverged commits in `~/git/onix-core`; deploying from `origin/main` requires reconciling those local commits first.
