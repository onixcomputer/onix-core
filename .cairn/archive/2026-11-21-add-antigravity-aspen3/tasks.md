## Phase 1: Configuration

- [x] [serial] Confirm the pinned input supplies Google's `antigravity-cli` and `antigravity-hub`, and add both to Aspen3's existing machine-specific package list without changing other packages or inputs. r[onix.llm_agents.antigravity.scope] r[onix.llm_agents.antigravity.source]

## Phase 2: Verification

- [x] [serial] Evaluate effective package lists, prove both output paths match the pinned input, retain Aspen3's existing agents, and verify every other NixOS machine excludes both additions. r[onix.llm_agents.antigravity.scope] r[onix.llm_agents.antigravity.source]
- [x] [serial] Build both selected packages, run `agy --help`, and inspect the app launcher, desktop entry, and icon. r[onix.llm_agents.antigravity.launchers]
- [x] [serial] Run the proposal, design, and tasks gates and repository lifecycle validation. r[onix.llm_agents.antigravity.scope]

## Verification Evidence

- Effective NixOS package evaluation passed assertions for both pinned input output paths and retention of `grok-bot`, `pi`, `openspec`, `hermes-agent`, `omp`, and `qwen-code` on Aspen3.
- Both additions are absent on the other 13 NixOS configurations: `aspen1`, `aspen2`, `bonsai`, `britton-desktop`, `britton-fw`, `chv-dev1`, `chv-dev2`, `chv-dev3`, `pine`, `spark-6d1b`, `spark-a0a0`, `spark-e442`, and `utm-vm`.
- Selected outputs: `/nix/store/gv3gx68rzkz4s78y2kvfr7bg5xwhlc1m-antigravity-cli-1.5.5` and `/nix/store/kxsqq00yzjxdqxim2smp57g2pkx28646-antigravity-hub-2.31.0`.
- The remote package build failed because the farm had no connected, non-draining x86_64-linux workers. Both exact derivations then built successfully with `nix build --option builders '' --no-link`.
- `agy --help` exited successfully with an isolated temporary home. The executable app launcher, icon, `Name=Antigravity`, `Exec=antigravity %U`, and `x-scheme-handler/antigravity` desktop metadata all passed checks. No Google sign-in or graphical app session was started.
- All three Cairn gates passed with no issues, and repository lifecycle validation passed with no findings using `/home/brittonr/.cargo-target/debug/cairn` 0.2.1 and the canonical source checkout's explicit policy. The installed CLI rejected the policy's `generated_agent_workflow_policy` field; canonical `nix run` attempts stalled on the remote farm and local automatic GC, so the already-built current CLI supplied the working validation route.

## Phase 3: Deployment (subsequent user request)

- [x] [serial] Build the Aspen3 toplevel, compare its closure and dry-activation plan with the running generation, and deploy the built candidate without a reboot. r[onix.llm_agents.antigravity.scope]
- [x] [serial] Verify both installed command paths as `brittonr`, run CLI help on Aspen3, check the deployed desktop entry and icon, and remove temporary deployment roots. r[onix.llm_agents.antigravity.source] r[onix.llm_agents.antigravity.launchers]

### Deployment Evidence

- The user explicitly requested deployment after the initial configuration-only closeout. The built candidate was copied over SSH to `root@100.108.13.4`, temporarily GC-rooted, previewed with `dry-activate`, set as the system profile, and activated with `switch-to-configuration switch`.
- Aspen3 moved from generation 128 (`/nix/store/4222vkq2i74i8z6d5nxyv988jfws63qi-nixos-system-aspen3-26.11.20261106.4fe25e1`) to generation 129 (`/nix/store/sjv9jdq0qr302k6zndh8dzhaiz7blr2x-nixos-system-aspen3-26.11.20261106.4fe25e1`). Both `/run/current-system` and the system profile point at the candidate.
- The preview reported exactly two added packages, `antigravity-cli` 1.5.5 and `antigravity-hub` 2.31.0, increasing the closure by 878 MiB. The kernel and initrd are unchanged. Activation restarted Polkit and reloaded D-Bus; the existing Niri process IDs (75207 and 75530) remained unchanged.
- Activation exited 0. It emitted an Aspen3 storage warning because ZFS could not increase the `zroot/root` reservation to 125627793408 bytes (`size is greater than available space`); storage configuration was not changed as part of this deployment. Post-deployment system state is `running`, with no failed units, and SSH, Polkit, and D-Bus are active.
- As `brittonr`, `agy` and `antigravity` resolve through `/run/current-system/sw/bin` to the exact pinned package outputs recorded above. `agy --help` passed with an isolated temporary home; the deployed `Antigravity` desktop entry, executable launcher, icon, and `antigravity://` handler passed checks. No Google account enrollment or graphical application session was started.
