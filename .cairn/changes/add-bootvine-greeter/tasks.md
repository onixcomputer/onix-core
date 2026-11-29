## Phase 1: Add pinned boot presentation

- [x] [serial] Add the pinned Bootvine flake with shared inputs and verify that existing lock nodes do not move. r[onix.bootvine.source]
- [x] [serial] Replace the greeter tag's Plymouth display with Bootvine while preserving greetd and excluding other machine classes. r[onix.bootvine.scope] r[onix.clan_deploy.initrd.quiet]

## Phase 2: Verify configured behavior

- [ ] [serial] Evaluate affected machines and isolated real NixOS boot/initrd/shutdown configuration. r[onix.bootvine.lifecycle] r[onix.bootvine.scope]

The isolated real NixOS module evaluation passed, including initrd/stage-2/shutdown target wiring and package inclusion. Full four-machine evaluation is blocked by the repository's unavailable `nix-wasm-plugins-preinitialized.drv`; a local-only prerequisite build did not complete within 600 seconds. No full-machine evaluation success is claimed.

- [x] [serial] Build and exercise the pinned package and upstream slow-services VM scenario, recording observed results or exact environmental blockers without deploying production machines. r[onix.bootvine.lifecycle]
- [x] [serial] Run native Cairn gates/validation and record the completed configuration change. r[onix.bootvine.source] r[onix.bootvine.lifecycle]
