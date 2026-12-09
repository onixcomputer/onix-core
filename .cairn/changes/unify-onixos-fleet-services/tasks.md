## Phase 1: Upstream Module Contracts (`onixcomputer/onix-modules`)

- [ ] [serial] Pin `onixcomputer/onix-modules` revision containing `modules/iroh-fleet.ncl`, `modules/molten-node.ncl`, and `tests/iroh-molten-fleet.ncl` (from `.cairn/changes/add-iroh-molten-fleet-modules/`) linked to r[onix.onixos_fleet_services.upstream_modules].
- [ ] [parallel] Verify positive and negative Nickel contract tests in `onixcomputer/onix-modules` pass under `nickel typecheck` and `nickel export` linked to r[onix.onixos_fleet_services.upstream_modules].

## Phase 2: Unified `onix-core` Service & Instance Bindings

- [ ] [parallel] Wire OnixOS service bindings for `kiln-fleet`, `mantle-fleet`, `herdr-iroh`, `molten-node`, and `iroh-fleet` (`iroh-ssh`, `iroh-dns`, `iroh-relay`) in `onixos/services/` and `onixos/instances/` linked to r[onix.onixos_fleet_services.unified_units].
- [ ] [parallel] Enforce zero `.sh`/`.py` unit wrappers and `<= 150 MiB` ESP budget assertions in `onixos/tests.ncl` linked to r[onix.onixos_fleet_services.zero_posix_closure].
- [ ] [serial] Register all unified service instances in `onixos/inventory.ncl` for `aspen2`, `aspen1`, `aspen3`, and `britton-desktop` linked to r[onix.onixos_fleet_services.unified_units].

## Phase 3: Lattice Gate Verification & Scorecard Alignment

- [ ] [serial] Run Lattice workflow `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` to produce BLAKE3-pinned `onixos-gen-manifest.json` receipts for each fleet host linked to r[onix.onixos_fleet_services.lattice_gate].
- [ ] [serial] Execute `nu benchmarks/fleet-vs-k8s/run.nu` and verify `cairn validate --strict` and `cairn gate` pass before archiving linked to r[onix.onixos_fleet_services.lattice_gate].
