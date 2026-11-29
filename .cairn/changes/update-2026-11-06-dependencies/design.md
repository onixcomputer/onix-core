# Design: Refresh the 2026-11-06 dependency locks

## Context

The root flake declares moving upstream inputs alongside immutable compatibility and admission pins. The separate `devenv.yaml` follows the root flake's experimental DGX machine canary and selected infrastructure inputs. The installed `devenv` command is a flake-integration wrapper, not the standalone lock-management CLI.

## Decisions

### Decision: Update moving references, not reviewed pins

Run the native Nix lock updater against the existing declarations. Keep `flake.nix` and `multiverse.lock` unchanged unless an observed consumer incompatibility requires a scoped, documented repair. Do not remove a compatibility workaround merely because an upstream revision changed.

### Decision: Keep both environment locks coherent

Use the standalone environment's native lock-management path, or an equivalent Nix lock operation over its declared input graph, to resolve `onix-core` and its follows against the refreshed root lock. Do not hand-copy root graph nodes into `devenv.lock`.

### Decision: Verify consumers without deploying

Evaluate the machine configurations and the development shell with the refreshed lock, build focused affected checks where practical, and exercise an actual local tool from the refreshed environment. Record command exit codes and output. Do not activate NixOS, restart services, alter secrets, or claim fleet runtime verification from evaluation alone.

### Decision: Migrate only interfaces removed by the refreshed dependencies

- Replace the removed `services.scx` interface with `services.scx-loader.config.default_sched`, retaining `scx_bpfland` on performance-tuned hosts and the desktop's disabled override.
- Replace the archived `ltex-ls` package and every classic Helix server reference with the existing repository's `ltex-ls-plus` convention.
- Refresh Grafana's typed and generated email-template manifests to 13.3.0. All eighteen packaged upstream files retain their previous BLAKE3 hashes; retain version, uniqueness, hash, and tamper checks unchanged.
- Remove the redundant Cloud Hypervisor systemd-initrd selector. Move native Spark root selection into a required oneshot after `sysroot.mount` and before `initrd-root-fs.target` and `initrd-parse-etc.service`. Preserve the marker guard, retained DGX root, shared `/nix` and `/home`, GRUB hook, and trial-revert policy.

### Decision: Correct verification environment, not shell configuration

The subprocess environment did not contain `PWD`. The documented impure devenv integration reads that variable, so evaluating the shell without it fails root discovery. Supply the actual repository working directory during verification; no shell source workaround is needed. Temporarily use reachable public binary caches for checks because both configured Aspen cache ports refused connections; do not alter repository cache policy.

For final fleet evaluation, retain cached Git references with a verification-only extended tarball TTL while permitting reachable public binary substitutes. The combined `--offline` attempt disabled substitution and timed out building uncached import-from-derivation dependencies; normal per-machine evaluation with substitutes completed all fourteen configurations. This changes no repository cache settings or input identities.

### Decision: Publish the explicitly approved secure Penpot upgrade

The creative profiles' Penpot Desktop 0.23.2 selects EOL Electron 42.11.18 and prevents workstation evaluation. The operator selected a package-only onixpkgs publication of upstream 1.0.1 with Electron 45, rather than app removal or an insecure exception. Prepare that package from the common GitHub/Radicle main in an isolated worktree, preserving the primary checkout's unrelated pending changes. Its scoped nixpkgs cohort supplies Electron 45.2.1 without moving onixpkgs' shared base or the consumer's declared pins. Build the package, observe its real isolated desktop surface, evaluate both affected workstations, publish to the configured main remotes, and relock this repository to the published revision.



## Risks / Trade-offs

- A broad input refresh can expose upstream option, package, or platform incompatibilities. Repair only observed breakage in dependency consumers; unrelated pending work remains intact.
- Existing incomplete Cairn changes and unrelated worktree failures can affect repository-wide validation. Record their exact scope instead of silently editing them.
- Preserving admission pins intentionally leaves those cohorts on reviewed versions; a general refresh is not authorization to re-admit hardware runtimes or deploy a new cohort.

## Verification

- `evidence/lock-refresh.json` records all 26 advanced root revisions, retained immutable pins, unchanged declarations and Bun constraint, and exact identity agreement for all 64 standalone root inputs.
- `evidence/consumer-smoke.json` records successful derivation evaluation for all fourteen NixOS configurations, `britton-air`, and the default development shell against the published lock, plus the updated `mvs lock status` command and runnable LTeX+ 18.7.0 executable with Java 21.0.12.1. The published Penpot package resolves to the exact output exercised by the isolated application smoke.
- Scheduler evaluation preserves the disabled desktop and enabled `scx_bpfland` defaults on aspen1/aspen3. Building the real generated TOML yields `default_sched = "scx_bpfland"`.
- The evaluated native root-selection script passed a real mount-namespace/chroot smoke: an absent marker failed before mount changes; the marked root retained DGX OS and shared `/nix` and `/home` through actual bind mounts, including write-through checks. Service dependencies gate root-fs admission and fstab parsing on this transition.
- The existing multiverse module, Nickel file-import, Grafana email content/tamper, native disk-admission, and tag-registry checks built successfully. The maintained Python suite passed all 123 tests after the compatibility migrations.
- Nix formatting and dead-code checks passed for the migrated consumers. Statix passed four files; native-root.nix retains its pre-existing repeated stage-2 `systemd` attribute-group warning rather than mixing unrelated regrouping into the boot migration.
- The evaluated Qwen command still selects the admitted `/nix/store/aj5wfbg0slndcp7szj9h9jggqczli77c-qwen38-0.1.0` package and its reviewed policies.
- `evidence/penpot-upgrade.json` records the built Penpot Desktop 1.0.1/Electron 45.2.1 package, its actual isolated desktop/login rendering, successful workstation candidate evaluation, and package-only commit `d3f30b0e2827e256284f0d048c4d63b6beb1a883`. GitHub main and the local Radicle canonical main accepted the commit; Radicle reported no seeds, so peer replication is not claimed. Both consumer locks now select that exact revision, and all 64 root input identities agree with the standalone graph. No insecure-package exception was added.

No machine was deployed or activated, no service was restarted, and no hardware boot or model-serving run was performed. Derivation evaluation is not a claim that every fleet closure was built.

