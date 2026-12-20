## Phase 1: Kamacite Nickel Fleet Policy Schemas & Multi-Target Projection

- [ ] [task:t1] [serial] Author Kamacite Nickel policy schemas under `onixos/contracts/kamacite/` for `mantle-fleet`, `mantle-daemon`, `onixos-gc`, `onixos-converged`, `fleet-rising-tide.ncl`, `tern-remote`, and `onixos-rescue-iroh` with strict bounds and canonical BLAKE3 digest contracts. r[onix.kamacite.fleet_policy_nickel_schemas]
- [ ] [task:t2] [parallel] [after:t1] Bind `onixos/services/{mantle-fleet,mantle-daemon,onixos-gc,onixos-converged,tern-remote,onixos-rescue-iroh}.ncl` and `onixos/dag/fleet-rising-tide.ncl` to the Kamacite schemas and add positive + negative contract tests in `onixos/tests.ncl`. r[onix.kamacite.fleet_policy_nickel_schemas]
- [ ] [task:t3] [serial] [after:t1] Wire deterministic Kamacite projection checks verifying that all 7 schemas project reproducibly to `#![no_std]` Rust, Lean 4, and `kamacite-preserves-packed-canonical-v2` with golden BLAKE3 parity against `brittonr/aspen` and `OnixResearch/kiln`. r[onix.kamacite.deterministic_rust_lean_preserves_projection]

## Phase 2: Build-Time Cross-Repo CLI & JSON/Preserves Contract Verification Gate

- [ ] [task:t4] [serial] Pin locked CLI & JSON/Preserves contract manifests (`mantle`, `molten`, `onix`, `kiln-fleet`) under `onixos/contracts/cli/` with revision-bound BLAKE3 provenance checks tied to flake inputs. r[onix.contracts.locked_cross_repo_json_and_digest_schema_check]
- [ ] [task:t5] [serial] [after:t2] [after:t4] Implement the build-time cross-repo CLI & JSON contract verifier inspecting every systemd `ExecStart*` directive and Nushell AST invocation across `onixos/services/*.ncl` and `onixos/dag/*.ncl` (rejecting nonexistent binaries like `mantled`, unknown flags like `--manifest`/`--plan-id`, unknown JSON fields, and `b3:` digest mismatches), and wire it into `onixos/tests.ncl` and `nix flake check` with negative regression fixtures. r[onix.contracts.build_time_execstart_and_nu_cli_gate] r[onix.contracts.locked_cross_repo_json_and_digest_schema_check]

## Phase 3: 30-Second `chaoscontrol` KVM Shadow Boot Merge Gate on `aspen2`

- [ ] [task:t6] [serial] [after:t5] Implement `workflows/onixos-shadow-boot-aspen2.ncl` and integrate it into `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` to execute a deterministic <=30s `chaoscontrol` KVM shadow boot on `aspen2` asserting `FAILED_UNITS=0` and emitting a BLAKE3-pinned receipt or shrunk `kiln.failure-trace.v1` artifact. r[onix.shadow_boot.aspen2_30s_kvm_merge_gate]
- [ ] [task:t7] [serial] [after:t6] Add the two mandatory live guest probes to the `aspen2` KVM shadow-boot harness: (1) real offline `cargo build` through `RUSTC_WRAPPER=/etc/kiln/mantle-rustc-wrapper.nu` catching `ELOOP`/exit-70 regressions, and (2) real `/etc/onix/bin/onixos-mantle-gc.nu --dry-run` against live `molten mantle-coord`, plus negative fault-injection tests proving regressions fail the merge gate. r[onix.shadow_boot.rustc_wrapper_and_mantle_gc_live_probes]

## Phase 4: Verification & Cairn Sync

- [ ] [task:t8] [serial] [after:t3] [after:t5] [after:t7] Run full `onix-core` verification (`nickel typecheck`, Kamacite projection parity checks, build-time CLI/JSON contract gate with positive & negative fixtures, 30s `aspen2` `chaoscontrol` KVM shadow boot gate, and `cairn validate`) and sync this change upon implementation completion. r[onix.kamacite.fleet_policy_nickel_schemas] r[onix.kamacite.deterministic_rust_lean_preserves_projection] r[onix.contracts.build_time_execstart_and_nu_cli_gate] r[onix.contracts.locked_cross_repo_json_and_digest_schema_check] r[onix.shadow_boot.aspen2_30s_kvm_merge_gate] r[onix.shadow_boot.rustc_wrapper_and_mantle_gc_live_probes]
