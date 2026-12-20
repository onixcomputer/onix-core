## Why

Recent OnixOS fleet rollout fixes (`1d360544` and `d528a558`) exposed three expensive integration gaps that currently surface only after building and activating a host generation:

1. **Unprojected, hand-typed Nickel fleet policies drift from Rust and formal proofs:** Fleet service and DAG contracts in `onixos/services/{mantle-fleet,mantle-daemon,onixos-gc,onixos-converged,tern-remote,onixos-rescue-iroh}.ncl` and `onixos/dag/fleet-rising-tide.ncl` are written as standalone Nickel records with ad-hoc JSON serialization. Policy fields, `b3:` digest prefixes, and bounds routinely drift from Rust consumers (`mantle`, `molten`, `onix`, `kiln-fleet`) and formal invariants.
2. **String-interpolated `ExecStart` commands and `.nu` scripts escape compile-time validation:** Systemd `ExecStart` strings and embedded Nushell scripts (`/etc/kiln/mantle-rustc-wrapper.nu`, `/etc/onix/bin/onixos-mantle-gc.nu`) are evaluated as opaque strings during `nickel export`. Nonexistent binary names (`mantled` instead of `mantle ... serve`), nonexistent CLI flags (`--manifest`, `--plan-id`), or mismatched `b3:` digest formats only blow up at runtime when systemd starts a unit or a timer fires.
3. **Static Nickel tests cannot catch kernel/runtime regressions like symlink `ELOOP` or exit-70 wrapper failures:** Unit assertions in `onixos/tests.ncl` verified string substrings inside `mantle-rustc-wrapper.nu` while missing real `ELOOP` symlink-loop / exit-70 failures under `RUSTC_WRAPPER` and live `onixos-mantle-gc.nu` <-> `molten mantle-coord` protocol drift until `d528a558`.

Authoring fleet policy contracts in Kamacite Nickel schemas with deterministic `#![no_std]` Rust / Lean 4 / `kamacite-preserves-packed-canonical-v2` projection, enforcing a build-time cross-repo CLI & JSON contract verification gate over every `ExecStart` and `.nu` invocation, and gating `onix-core` merges on a 30-second `chaoscontrol` KVM shadow boot on `aspen2` eliminates all three failure classes before merge.

## What Changes

- **Kamacite Nickel fleet policy schemas projecting to `#![no_std]` Rust, Lean 4, and canonical Preserves v2:**
  - Author canonical Kamacite Nickel policy schemas for `onixos/services/mantle-fleet.ncl`, `onixos/services/mantle-daemon.ncl`, `onixos/services/onixos-gc.ncl`, `onixos/services/onixos-converged.ncl`, `onixos/dag/fleet-rising-tide.ncl`, `onixos/services/tern-remote.ncl`, and `onixos/services/onixos-rescue-iroh.ncl`.
  - Project each schema deterministically via Kamacite into `#![no_std]` Rust types, Lean 4 specification modules, and `kamacite-preserves-packed-canonical-v2` binary envelopes so `onix-core`, `aspen`, `mantle`, `onix`, and `kiln` share bit-identical Preserves BLAKE3 identities.
- **Build-time cross-repo CLI & JSON contract verification gate:**
  - Pin locked CLI & JSON/Preserves contract manifests exported by `mantle`, `molten`, `onix`, and `kiln-fleet` under `onixos/contracts/cli/` (e.g., `mantle-cli-contract.v1.json`, `molten-cli-contract.v1.json`, `onix-cli-contract.v1.json`, `kiln-fleet-cli-contract.v1.json`).
  - Add a build-time contract verifier invoked by `onixos/tests.ncl` and `nix flake check` / Lattice CI that extracts every `ExecStart*` directive from generated systemd units and every external CLI invocation + JSON/Preserves field access from generated `.nu` scripts, failing evaluation/build immediately on unknown binaries (`mantled`), unknown subcommands/flags (`--manifest`, `--plan-id`), invalid argument types, or `b3:` digest format mismatches.
- **30-second `chaoscontrol` KVM shadow boot merge gate on `aspen2`:**
  - Add a fast, deterministic 30-second `chaoscontrol` KVM shadow boot gate executed on `aspen2` (wired into `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` and `onix-core` merge-train CI) that boots the candidate OnixOS generation and verifies:
    1. `FAILED_UNITS=0` (zero failed systemd units after boot settle).
    2. A real `cargo build` executing through `/etc/kiln/mantle-rustc-wrapper.nu` (catching `ELOOP`, symlink-resolution, socket-handover, and exit-70 regressions).
    3. A real `onixos-mantle-gc.nu --dry-run` against live `molten mantle-coord` (verifying canonical Preserves lease/fence handshake and zero protocol/flag drift).

## Impact

- **Cross-Repo Dependencies & Producers:**
  - **Upstream producers:**
    - `OnixResearch/kamacite` (Nickel -> `#![no_std]` Rust / Lean 4 / `kamacite-preserves-packed-canonical-v2` projection toolchain).
    - `brittonr/aspen` (`kamacite-preserves-world-receipts-and-pinned-tcb-trust` exporting `contracts/molten-cli-contract.v1.json` and consuming Kamacite Preserves v2).
    - `OnixResearch/mantle`, `onixcomputer/onix`, and `OnixResearch/kiln` (exporting locked CLI/JSON contract manifests for `mantle`, `onix`, and `kiln-fleet`).
    - `brittonr/chaoscontrol` (deterministic KVM shadow-boot runner on `aspen2`).
- **Files:**
  - `onixos/services/mantle-fleet.ncl`, `onixos/services/mantle-daemon.ncl`, `onixos/services/onixos-gc.ncl`, `onixos/services/onixos-converged.ncl`, `onixos/services/tern-remote.ncl`, `onixos/services/onixos-rescue-iroh.ncl`
  - `onixos/dag/fleet-rising-tide.ncl`, `onixos/dag/dag-schema.ncl`
  - `onixos/contracts/kamacite/` (Kamacite Nickel fleet policy schemas & deterministic projection checks)
  - `onixos/contracts/cli/` (locked `mantle`, `molten`, `onix`, `kiln-fleet` CLI/JSON contract manifests + verifier)
  - `onixos/tests.ncl` (build-time CLI/JSON contract verification + positive/negative fixtures)
  - `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl`, `workflows/onixos-shadow-boot-aspen2.ncl` (30-second KVM shadow boot merge gate on `aspen2`)
- **Testing:**
  - `nickel typecheck` + `nickel export` across all 7 Kamacite fleet policy contracts and deterministic projection parity checks (`#![no_std]` Rust, Lean 4, `kamacite-preserves-packed-canonical-v2`)
  - Negative build-time CLI/JSON contract tests proving `mantled`, `--manifest`, `--plan-id`, and double `b3:b3:` / uppercase hex digests fail build evaluation
  - 30-second `chaoscontrol` KVM shadow boot on `aspen2` proving `FAILED_UNITS=0`, real `cargo build` via `/etc/kiln/mantle-rustc-wrapper.nu` (zero `ELOOP` / exit-70), and real `onixos-mantle-gc.nu` dry-run against `molten mantle-coord`, plus negative fault injection proving regression detection fails the merge gate
