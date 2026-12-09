## Phase 1: Implementation

- [x] [serial] Disable `restartIfChanged`/`stopIfChanged` on `rex.service` (`98c4f0b9`) and wire `agy` OSC 7577 Program Resume + `resume.trust.agy` (`a1f02db1`). r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.core]
- [x] [serial] Enable `--resume-programs` on `rex-auto-resurrect`, wire `omp` OSC 7577 + `resume.trust.omp`, add `agy` interrupted-turn recovery on `SessionStart`, and harden `qwen38-p150x2` (`LimitCORE=0`, bounded restarts) + Prometheus crash-loop/core-unit alerts. r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.core]
- [x] [serial] Implement `rex-niri pour --migrate [--sync-git] [--close-source]` with quiesced per-conversation state transfer and fail-closed git delta sync. r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.cli]
- [x] [serial] Add declarative Rio client (`Plain` mode + `rex-rio`), fleet-aware custom regex Hints in Rio & Kitty, OSC 133 prompt markers + jumping, host-colored Canario Spaces, Quake `rex.scratch` overlay, and live `rex-fleet` pane previews. r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.cli]
- [x] [serial] Verify all Nix flake checks, Niri/Noctalia/Rio/Kitty config renders, and `pkgs/rex-niri` Rust tests pass cleanly. r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.verification]
