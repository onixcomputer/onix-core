## Why

An in-Rex NixOS switch killed `rex.service` mid-deploy, interrupting live `agy`/`omp` agents without OSC 7577 resume records, while `qwen38-p150x2` silently burned ~4.5 GiB/min of NVMe in crash-loop coredumps and cross-host agent migration lacked state transfer. Simultaneously, Rio & Canario demonstrate high-leverage workspace ergonomics (live pane previews, host-colored Spaces, persistent Quake quick-terminal, fleet regex Hints, OSC 133 prompt jumping, and Plain-mode Rio client) that directly strengthen the Rex + Niri/Noctalia workflow.

## What Changes

- **Switch safety & Program Resume (`modules/rex/`, `modules/llm-agents/`)**: `rex.service` `restartIfChanged = false` / `stopIfChanged = false` (`98c4f0b9`), `agy` OSC 7577 + `resume.trust.agy` (`a1f02db1`), `omp` OSC 7577 + `resume.trust.omp`, `rex-auto-resurrect --resume-programs`, and `agy` interrupted-turn recovery context injection on `SessionStart`.
- **Live cross-host agent migration (`pkgs/rex-niri/`)**: `rex-niri pour --migrate [--sync-git] [--close-source]` with UUID-validated `agy`/`claude`/`omp` state transfer (excluding live SQLite `conversation_summaries.db*`), source quiesce, and fail-closed git delta sync.
- **Host crash-loop hygiene (`machines/britton-desktop/`, `modules/monitoring/`)**: `qwen38-p150x2` `LimitCORE = "0"` + bounded restart policy, plus `SystemdUnitCrashLoop` and `CoreFleetServiceInactive` Prometheus alert rules.
- **Rio/Canario UX adaptations (`inventory/home-profiles/brittonr/noctalia/`, `base/`)**: Declarative Rio client in `navigation.mode = "Plain"` + `rex-rio` wrapper, fleet-aware custom regex Hints in Rio & Kitty, OSC 133 Fish prompt markers + prompt jumping, Niri + Noctalia host-colored Spaces, persistent Quake `rex.scratch` floating overlay (`rex-quick-toggle`), and throttled non-focus-stealing live pane previews in Noctalia `rex-fleet`.

## Impact

- **Files**: `modules/rex/{nixos.nix,init.lua}`, `modules/llm-agents/{default.nix,rex-osc7501-hook.sh,rex-osc7501.ts}`, `machines/britton-desktop/configuration.nix`, `pkgs/rex-niri/src/{lib.rs,migrate.rs,bin/rex_niri.rs}`, `inventory/home-profiles/brittonr/noctalia/{rio.nix,kitty.nix,import.nix,niri.nix,rex-niri.nix,plugins/rex-fleet/**}`, `inventory/home-profiles/brittonr/base/shell-functions.ncl`, `flake-outputs/_module-checks.nix`.
- **Testing**: `nix build` flake checks (`rex-service-switch-safety`, `rex-agy-osc7577-resume`, `desktop-resilience-generated`, `storage-monitoring-generated`) + `cargo test` in `pkgs/rex-niri`.
