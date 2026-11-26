## Context

The existing `greeter` tag selects greetd and Plymouth for four x86_64-linux machines. Its splash-only settings include `splash` and forced initrd status suppression. Bootvine also brings a virtual terminal to the foreground, so running both boot displays is unnecessary and risks competing console ownership.

The attached review identifies Bootvine 0.1.3 at commit `a7e33b453a82ecfe9e98d060008b3b20b6924f62`. The pinned upstream module installs its boot/shutdown systemd units, enables them in the appropriate targets, includes the package in the systemd initrd, and wires the hibernation-resume console. The repository's current nixpkgs module list has no Bootvine module.

## Decisions

1. Consume the exact upstream flake rather than changing the main nixpkgs pin, copying a module, or defining custom services. Follow the existing root nixpkgs and rust-overlay inputs. Keep every pre-existing lock node unchanged.
2. Enable Bootvine in `inventory/tags/greeter.nix`, where the existing local-console boot presentation is already owned. Default scope is britton-desktop, aspen3, bonsai, and britton-fw; do not enable it on headless or native Spark machines or Darwin.
3. Remove the greeter tag's Plymouth enable/theme and `splash`/`rd.systemd.show_status=false` parameters. Keep its quiet/udev settings and use `boot.consoleLogLevel = 3` for early errors, as upstream recommends. Bootvine temporarily quiets the console and restores status output itself. Do not change the unused COSMIC tag.
4. Preserve the existing greetd command and login/security configuration. The upstream slow-services VM already exercises Bootvine yielding to greetd, preserving its PID across switch-root, and returning during shutdown; reuse that scenario instead of adding source-string or forwarding tests.
5. This is a configuration addition, not a deployment request. Do not activate the host or reboot it. Live behavior becomes effective only after a normal system rebuild and subsequent boot.

## Verification Plan

- Generate only the new Bootvine lock dependency graph and compare all pre-existing nodes with the captured baseline.
- Evaluate the four greeter consumers and an isolated NixOS evaluation using the real pinned upstream module, checking Bootvine initrd/stage-2/shutdown enablement, Plymouth being off, and unchanged greetd commands.
- Build the pinned executable and exercise its defaults/config checker.
- Run the upstream `vm-slow-services` check, which verifies the actual boot UI, initrd transition, greetd handover, and shutdown UI.
- Run native Cairn proposal/design/tasks gates and canonical validation. Record precisely which checks ran and any external blocker.

## Verification Results

- The targeted input lock adds Bootvine and its Crane dependency (358 nodes versus 356 before); Bootvine follows the existing root nixpkgs and rust-overlay. Its resolved source is `/nix/store/qs4l5hqn9m844a487k3pg30bwqrygmdp-source`, at the requested revision and source hash `sha256-aPJtMiIqt8tb+ZsgKhVH3zmGWjRRzukUzXj64X1mhpI=`.
- An isolated real NixOS evaluation using the modified greeter tag and the pinned upstream module passed all assertions. Bootvine 0.1.3 is enabled; both initrd and stage-2 boot units are wanted by `sysinit.target`; shutdown is wanted by `shutdown.target`; the package is included in both systemd environments; Plymouth is false; console log level is 3; the default tuigreet/Hyprland command remains unchanged.
- Proposal, design, and tasks gates passed with no issues. Installed Cairn validation passed again after the verification record was added: 48 active changes, no issues or findings. The tasks gate does not prove the unchecked full-machine evaluation succeeded; that blocker remains explicit.
- Initial checks encountered the unreachable configured cache at `100.100.103.95:39400`; subsequent checks use command-local public substituters only. Package realization then failed in the existing remote-build hook because its gRPC builder URL produces a current-load lock filename longer than the filesystem permits. Local-only verification avoids that unrelated builder configuration; no global Nix configuration is changed.
- The real Bootvine 0.1.3 package built successfully with local builders: `/nix/store/njps9fjvzcsa6bfizshk137wsgdyzdzs-bootvine-0.1.3`. Its executable generated its default TOML and accepted that configuration with `bootvine check`.
- The pinned upstream `vm-slow-services` check built and passed: `/nix/store/b02b8rx6rm2malgh6wn9626gzcl57adj-vm-test-run-bootvine-slow-services`. This exercises the actual initrd display, same-process switch-root continuity, stage-2 waiting tree, greetd console handover, status/log-level restoration, and shutdown display. No production machine was activated or rebooted.
- Full four-machine evaluation did not complete: the path-based attempt waited for another root input fetch, and the tracked Git-flake attempt timed out after 180 seconds. A read-only desktop evaluation identified the existing missing `/nix/store/y4xr2db16pdm9dafapn8d4w27fzj8jcz-nix-wasm-plugins-preinitialized.drv` prerequisite. A local-only build of `.#wasm-plugins` also failed to complete within 600 seconds. The isolated real module and VM checks passed, but no successful full workstation evaluation is claimed.
- The canonical `nix run path:/home/brittonr/git/OnixResearch/cairn#cairn -- validate ...` attempt did not complete within 90 seconds. Installed Cairn validation with the canonical explicit policy passed: 48 active changes, no issues or findings.
- The successful VM output path was no longer present when inspected later; no persistent recording or screenshot artifact is claimed. Its successful build result and the checks exercised by the pinned test are retained in the verification record.
- Keep this change active until full repository evaluation is available. No production activation, reboot, global cache change, or global builder change was performed.
- Removed the independent source download, throwaway evaluation script, temporary configuration, and temporary logs after verification. The retained evidence is `verification.json`; the active change is intentionally not archived while full-machine evaluation remains blocked.
