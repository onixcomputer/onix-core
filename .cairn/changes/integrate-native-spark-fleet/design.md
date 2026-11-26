# Native Spark host integration

## Decision

Use the existing inventory/core/machines.ncl -> Clan -> nixosConfigurations assembly. A kindling-spark tag imports the immutable spark-nixos release and shared native-host policy. Each machines/<host>/configuration.nix owns that box's disk UUID, LAN/fabric identity, direct routes, and mentat node address. The existing DGX/Devenv inventory is an installer path and is not the owner of these already-running hosts.

Keep the onix-core nixpkgs input unchanged. The spark-nixos input retains its validated nixpkgs revision for the signed Canonical 6.17.0-1029-nvidia / NVIDIA 580.173.02 cohort; preserve exact protected runtime package paths where needed. No durable configuration may depend on /home/brittonr/.config/spark-nixos or a source path in a workstation's Nix store.

## Preserved boundaries

- Keep the existing native root under the retained DGX OS filesystem, shared /nix and /home, model/cache binds, external GRUB hook, confirmation marker, and trial-revert conditions.
- Never write EFI variables or alter the saved GRUB default. A normal configuration activation may refresh only the managed NixOS GRUB entries.
- Retain hardware.dgx-spark.gpuClockCap = 2200 and the single upstream gpu-clock-cap service. Do not enable the separate legacy dgx-spark-power service.
- Override automatic NetworkManager defaults with the already-validated networkd topology. Preserve the existing mentat key by reference, never embed its bytes.
- Preserve brittonr uid/gid 1000, authorized access and passwordless sudo, with root SSH disabled. Audit Clan's non-root deployment and vars prerequisites before activation.
- Compare dry-activation effects and protected unit/process identities before switching. Do not accept an integration that stops the model or loses the fabric merely to change configuration ownership.

## Verification

Evaluate all three full generated configurations, realize their systems with the selected build path, and record exact kernel/driver/clock/network/deploy facts. Exercise the normal Clan interface, then compare running generation, boot ID, protected service and model processes, fabric peers, GPU ceiling under load, and a real DeepSeek completion. Checks establish only the selected machines, inputs and observed run, not generic GB10 correctness or sustained thermal stability.

## Observed cutover

The first Clan activation exited successfully but stopped the NVIDIA CDI generator. Docker requires that unit, so all three model containers stopped even though the preview said Docker itself would not restart. Retain `evidence/clan-update.json`, `evidence/docker-dependency-incident.log`, and `evidence/post-switch-triage.json` as failed-run evidence. This attempt did not satisfy the no-model-restart requirement.

Restore the same existing container IDs, starting both workers before the head. `evidence/existing-container-restoration.json` records those actions, and `evidence/inference-after-restoration.json` records the restored real API answering `42`.

The native tag now sets `restartIfChanged = false` on the CDI generator as well as the protected daemons. `evidence/cdi-fixed-previews.json` shows that all three corrected previews leave it running. The second supported Clan deployment preserved Docker, mentatd, the console, networkd, NVIDIA persistence, the clock-cap unit, the CDI generator, and all model engine process identities. Original boot IDs, kernel/driver paths, mentat/console/persistence PIDs, LAN/fabric identity, GRUB defaults, confirmation markers, and the 16 GiB swapfiles remain intact. Active trial timers are safe only with their retained confirmation-marker condition. Do not disable that condition or mistake an active timer for an unconfirmed trial.

`evidence/cdi-fixed-continuity.json` binds the running generations to Clan's exact selected systems. Clan builds its archived flake without a Git revision, so those paths can differ from a working-tree realization. `evidence/continuous-inference-cdi-fixed-deployment.json` records 109 correct real completions spanning the second activation. A post-switch completion correctly generated integers 1 through 64. All 246 clock samples per host stayed below 2200 MHz, with peaks of 2177, 2190, and 2197 MHz on spark-e442, spark-6d1b, and spark-a0a0 respectively.

The corrected repeatable deployment passes. The first activation remains an interruption, not a zero-downtime success. The policy does not prevent manual or device-triggered CDI restarts, and the observations do not establish a new-kernel boot, firmware behavior, or sustained thermal stability.

## Rollback

Retain the existing private configurations and pre-cutover system identities as historical recovery inputs. A failed preview is not permission to restart models or reboot. Use the prior realized generation through the same non-root/sudo activation boundary if a reversible activation needs rollback, and verify serving again. Existing DGX OS boot recovery stays unchanged.
