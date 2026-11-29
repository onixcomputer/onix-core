## Phase 1: Package

- [x] [serial] Confirm the locked `llm-agents` revision packages `herdr-app` and `herdr-core`, inspect how the app discovers its core, and build `herdr-app` against the repo nixpkgs. r[onix.aspen3.herdr_app.source] r[onix.aspen3.herdr_app.core]
- [x] [serial] Run the built `herdr-app --version` and `herdr-core --version` and record that the app's minimum core version (0.1.11) is satisfied by 0.1.18. r[onix.aspen3.herdr_app.core]

## Phase 2: Wiring

- [x] [serial] Add `herdrAppPackage` from `inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}` to `brittonr`'s Home Manager packages on `aspen3`, keeping existing entries and the wrapped `herdr` untouched. r[onix.aspen3.herdr_app.install] r[onix.aspen3.herdr_app.scope]
- [x] [serial] Add the `aspen3-herdr-app` check with positive, negative, and core-discovery assertions. r[onix.aspen3.herdr_app.verification]

## Phase 3: Verification

- [x] [serial] Evaluate the `aspen3` and `britton-desktop` Home Manager package lists for the new package and its scope. r[onix.aspen3.herdr_app.install] r[onix.aspen3.herdr_app.scope]
- [x] [serial] Build the `aspen3-herdr-app` check. r[onix.aspen3.herdr_app.verification] r[onix.aspen3.herdr_app.core]
- [x] [serial] Run the Cairn proposal, design, and tasks gates and `cairn validate`. r[onix.aspen3.herdr_app.install]

## Phase 4: Build blocker and deployment

- [x] [serial] Repin `prev.opencode.node_modules`' fixed-output hash in `inventory/tags/common/shared-nix.nix`, because nixpkgs' opencode 2.2.5 at the pinned `nixpkgs-penpot` revision fails its FOD check under both bun 1.4.4 and the multiverse-locked 1.3.13. r[onix.opencode.node_modules.hash]
- [x] [serial] Build the `aspen3` toplevel, compare its closure with the running system, copy it, set the system profile, and activate it. r[onix.aspen3.herdr_app.deploy]
- [x] [serial] Start `herdr-app` in brittonr's Niri session and confirm the running process and window. r[onix.aspen3.herdr_app.deploy.window]

### Deployment evidence (2026-11-08)

- Toplevel `/nix/store/1pvkqmklsa1f527a3sc4yz4xmi2xqxpb-nixos-system-aspen3-26.11.20261104.6dadaf4`; closure 4825 paths against the running 4824. Normalised package names removed by the switch are only replaced ones (`scx_full` → `scx-loader` + `unit-scx_loader.service`, `ltex-ls` → `ltex-ls-plus`, `python3.14-zxing-cpp` → `zxing-cpp`, `niri-fcbc971` → rebuilt `niri`, `kicad-packages3d` content hash), plus `python3.14-mss`, and `herdr-app` 0.1.11 and `herdr-core` 0.1.18 are present.
- The closure copy used the AGENTS.md `/root/nix-daemon-nogc` `remote-program` wrapper because aspen3 had 19 GiB free against `min-free = 100 GiB`; the wrapper was removed after activation.
- `nix-env -p /nix/var/nix/profiles/system --set` and `switch-to-configuration switch` reached the candidate; `/run/current-system` and generation 106 link both point at it, and `nixos-version` reports `26.11.20261104.6dadaf4`.
- `scx_loader.service` failed its first start after the switch (`Action org.scx.loader.manage-schedulers is not registered`) until `polkit.service` was restarted; it is active now. `tailscale-host-sync.service` failed one timer run during the switch and succeeded on the next start. `systemctl is-system-running` is `running` with no failed units.
- `herdr-app` resolves as `/etc/profiles/per-user/brittonr/bin/herdr-app`, reports `herdr-app 0.1.11`, keeps running in brittonr's Niri session (PID 1617355, 60+ s), and Niri lists a focused window titled `Herdr` with app ID `herdr-app`. It created `~/.config/herdr-app` (with its own socket). It logs GPUI Vulkan shader-validation warnings and a zbus cache warning, both non-fatal.

### Merge evidence (2026-11-08): origin/main herdr-iroh pin a342b855

- `origin/main` `7871d0da` merged into the local `08f9b24e` line as merge commit `f82bcd25`; the uncommitted tree (280 paths) was stashed before the merge and restored after it, and both the Herdr desktop-app work and main's `herdr-iroh` pin survive.
- Conflicts resolved so both intents hold: `flake.nix` keeps the uncommitted `renews` input and takes main's `herdr-iroh` url `a342b855dbd6483fe6407baba69d28ecdac71501`; `inventory/tags/common/herdr-iroh.nix` keeps the uncommitted socket-ownership comment and takes main's `XDG_RUNTIME_DIR` block; `flake.lock` starts from the stashed lock and is relocked with `nix flake lock --update-input herdr-iroh`, whose only node revision delta is `herdr-iroh` `1ee15bf8506a…` → `a342b855dbd6…`.
- Toplevel `/nix/store/n814ass4qgcx23jcfj1a2mvfa8hyj19x-nixos-system-aspen3-26.11.20261104.6dadaf4`, built on aspen3 from the copied toplevel derivation (`nix build --option builders "" '<drv>^out'`) so the desktop did not have to rebuild the closure. Its closure against generation 106 differs in 17 paths only: `herdr-iroh-0.1.0` `66razj6r…` → `nbrxnkk2…`, `unit-herdr-iroh.service`, and the derivations that reference them (`system-units`, `system-path`, `man-paths`, `system_fish-completions`, `user-units`, `etc`, `dbus-1`, the polkit/dbus-broker `overrides.conf` restart triggers, and `unit-script-mandb-start`).
- `switch-to-configuration dry-activate` announced `herdr-iroh.service` plus `polkit.service` stop/start and a `dbus-broker.service` reload; the polkit and dbus-broker unit files are byte-identical apart from their embedded `X-Restart-Triggers` store paths, because `herdr-iroh` sits in `system-path`. The operator accepted those cascade restarts for this deploy.
- The switch exited 4 on the known celld/RustFS activation failure and reached the candidate anyway: `/run/current-system` and generation 107 link both point at `/nix/store/n814ass4qgcx23jcfj1a2mvfa8hyj19x-nixos-system-aspen3-26.11.20261104.6dadaf4`, `systemctl is-system-running` is `running` with no failed units, and no polkit or scx_loader follow-up was needed.
- `herdr-iroh.service` now has `Environment="XDG_RUNTIME_DIR=/run/user/1555"`, `ExecStart=/nix/store/nbrxnkk2ndjm20rrzpzpqg7n52g90d3q-herdr-iroh-0.1.0/bin/herdr-iroh serve …`, MainPID 3090028 whose `/proc/3090028/environ` carries `XDG_RUNTIME_DIR=/run/user/1555`, and logs a ready listener with no ssh config rejection. The `/root/nix-daemon-nogc` wrapper and the temporary GC root were removed afterwards.
- Herdr did not restart: `herdr-app` is still `/etc/profiles/per-user/brittonr/bin/herdr-app` (`herdr-app 0.1.11`, `/nix/store/pxwhqkc67v0yda59kh6091x0xmqwsdm1-herdr-app-0.1.11`) at PID 1617355, and the wrapped `herdr` 0.9.3 server (PID 206029) and its `herdr-core` 0.1.18 processes are the same ones from before the switch.
