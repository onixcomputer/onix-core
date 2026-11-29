## Phase 1: Discovery

- [x] [serial] Probe the OpenCode Go gateway with the user's keys: models, usage windows, both OpenAI APIs, streaming, the session requirement, spent-allowance and restricted-model errors, and the free model. r[onix.underclass.opencode_go.backend] r[onix.underclass.opencode_go.enrollment]
- [x] [serial] Map the locked Underclass backend, pool, token, admin and catalog paths, and the OMP extension APIs of the 18.3.0, 18.12.5 and 18.12.6 builds in use. r[onix.underclass.opencode_go.backend] r[onix.underclass.opencode_go.omp]

## Phase 2: Implementation

- [x] [serial] Add the upstream-style `opencode-go` backend commit with ADR 0027, README, unit, end-to-end and property tests, including the sticky-hit model-cooldown fix. r[onix.underclass.opencode_go.backend] r[onix.underclass.opencode_go.enrollment]
- [x] [serial] Carry the commit as `pkgs/underclass`, export it, and run it as the pool's `services.underclass.package`. r[onix.underclass.opencode_go.backend]
- [x] [serial] Advertise the pool's OpenCode Go models through the managed OMP provider for every OMP build in use. r[onix.underclass.opencode_go.omp]

## Phase 3: Verification and activation

- [x] [serial] Run the upstream suite on the patched source, build the package, and evaluate britton-desktop's unit and both machines' provider artifacts. r[onix.underclass.opencode_go.verification]
- [x] [serial] Exercise an isolated patched instance against the real gateway: enrollment, rejection of the expired key, free-model chat, streaming and Responses inference, spent-allowance failover with and without a session, OMP discovery and inference, and log redaction. r[onix.underclass.opencode_go.verification]
- [x] [serial] Activate the patched pool on britton-desktop through a runtime drop-in, enroll the two valid keys, and link the provider on britton-desktop and aspen3. r[onix.underclass.opencode_go.backend] r[onix.underclass.opencode_go.enrollment] r[onix.underclass.opencode_go.omp]
- [x] [serial] Verify live discovery and inference from both machines and the unchanged Codex catalog, and record the evidence and deployment limits. r[onix.underclass.opencode_go.verification]

## Phase 4: Mesh-LLM

- [x] [serial] Map how Mesh-LLM 0.72.2 discovers the desktop's `underclass` endpoint and relays its chat and translated Responses streams, and where the gateway limits the catalog to Codex. r[onix.underclass.mesh.gateway] r[onix.underclass.mesh.route]
- [x] [serial] Extend onixpkgs' gateway to advertise the pool's `opencode-go/` models and forward their chat completions unchanged except for Mesh-LLM's chat-template switches, one streamed event per chunk, with tests including a chunk-alignment regression that fails on the previous relay. r[onix.underclass.mesh.gateway]
- [x] [serial] Run the rebuilt gateway on britton-desktop through a runtime drop-in, then verify discovery and chat, streaming, tool-calling, Responses and refusal behavior through mesh transport from britton-desktop and aspen3, and the unchanged Codex path. r[onix.underclass.mesh.gateway] r[onix.underclass.mesh.route]
- [x] [serial] Push the gateway commit to onixpkgs `main` on GitHub and Radicle, move the `onixpkgs` input to it, and confirm that britton-desktop evaluates to the running gateway unit while other machines stay without it. r[onix.underclass.mesh.gateway]

## Phase 5: Deployment

- [x] [serial] Repair the working tree's britton-desktop build under nixpkgs `58deea6` (fetch-queue diagnostics rebase, tt-umd include order and GoogleTest deprecations, superseded pyopenjtalk and RWKV patches) and build the toplevel. r[onix.underclass.opencode_go.verification]
- [x] [serial] Check vars, preview units and dry-activate, switch britton-desktop to generation 876, retire both runtime drop-ins, and confirm the units run the generation's binaries. r[onix.underclass.opencode_go.backend] r[onix.underclass.mesh.gateway]
- [x] [serial] Re-verify the pool, OMP on both installed builds, and mesh inference from britton-desktop and aspen3 on the deployed generation. r[onix.underclass.opencode_go.verification] r[onix.underclass.mesh.route]

## Phase 6: OMP sessions, aspen3 and Codex capacity

- [x] [serial] Prove that a fresh OMP session on every installed build (britton-desktop 18.3.0 and 18.13.1, aspen3 18.12.6 and 18.13.1) offers the pool's Codex and OpenCode Go models in its model picker. r[onix.underclass.opencode_go.omp]
- [x] [serial] Find the open OMP sessions that still run the pre-update provider, validate a conversation-preserving restart through herdr on a throwaway session, and watch the stale sessions on both machines so each restarts once idle in an unfocused pane. r[onix.underclass.opencode_go.omp]
- [x] [serial] Deploy aspen3 from the same working tree, let Home Manager take over its provider link, and re-verify its tunnel, pool, mesh catalog and OMP picker. r[onix.underclass.opencode_go.omp] r[onix.underclass.mesh.route]
- [x] [serial] Enroll the cproof Codex subscription in the desktop pool through Underclass's device flow and verify inference through the pool, OMP and the mesh. r[onix.underclass.opencode_go.verification]

## Phase 7: Fork

- [x] [serial] Rebase the commit onto upstream `main` (`d7a0ccf2`), refuse manual refresh for OpenCode Go keys, publish it as `brittonr/underclass` `main` (`773c236d`), move the `underclass` input to the fork on onix-core `main` (`9914d811`), drop `pkgs/underclass`, and switch britton-desktop to generation 877. r[onix.underclass.opencode_go.backend]

Evidence: `verification.json`. britton-desktop runs generation 877 with a manual OMP provider link while its Home Manager fails; aspen3 runs generation 102 with a managed link.
