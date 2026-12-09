# OnixOS Fleet Services Unification Specification Delta

## Purpose

Replace fragmented NixOS/Clan fleet daemon definitions with a single typed Nickel OnixOS service surface covering Kiln Fleet, Mantle Fleet, Herdr-Iroh, Aspen/Molten, and Iroh (`iroh-ssh`, `iroh-dns`, `iroh-relay`), sourced upstream from `onixcomputer/onix-modules` and gated by `workflows/fleet-k8s-100x/onixos-gen-verify.ncl`.

## ADDED Requirements

### Requirement: Fleet service modules originate from upstream `onix-modules`

r[onix.onixos_fleet_services.upstream_modules] `onix-core` MUST source reusable OnixOS contracts for Iroh fleet mesh (`modules/iroh-fleet.ncl`) and Aspen/Molten cluster nodes (`modules/molten-node.ncl`) from pinned `onixcomputer/onix-modules` rather than duplicating untyped Nix modules locally.

#### Scenario: Upstream contract typecheck succeeds on valid fleet configuration

r[onix.onixos_fleet_services.upstream_modules.valid]
- GIVEN a fleet machine declaration in `onixos/inventory.ncl` referencing `iroh-fleet` and `molten-node`
- WHEN `nickel typecheck` evaluates the OnixOS inventory and `onixos/tests.ncl`
- THEN evaluation succeeds with zero contract violations

#### Scenario: Invalid fleet service configuration fails closed at Nickel evaluation

r[onix.onixos_fleet_services.upstream_modules.invalid]
- GIVEN a fleet service instance with a missing `EndpointId`, invalid port, or malformed role tag
- WHEN `nickel typecheck` or `onix check` evaluates the configuration
- THEN evaluation fails before any store closure is built

### Requirement: All five core fleet planes are declared as unified OnixOS units

r[onix.onixos_fleet_services.unified_units] Every OnixOS fleet host closure MUST declare typed units for Kiln Fleet (`kiln-fleet` / `kiln-fleet-agent`), Mantle Fleet (`mantle-cas`), Herdr-Iroh (`herdr-iroh`), Aspen/Molten (`molten-node` when in cohort), and Iroh (`iroh-ssh`, `iroh-dns`, `iroh-relay`) from a single `onixos/inventory.ncl` source of truth.

#### Scenario: Dry-run generation enumerates all required fleet units

r[onix.onixos_fleet_services.unified_units.enumerate]
- GIVEN `aspen2`, `aspen1`, `aspen3`, or `britton-desktop` evaluated under `onixos/inventory.ncl`
- WHEN `onix build --dry-run --json <host>` runs
- THEN the resulting unit graph includes all assigned fleet units with deterministic store paths

### Requirement: Unified closures enforce zero-POSIX and ESP budget invariants

r[onix.onixos_fleet_services.zero_posix_closure] Generated OnixOS fleet service units MUST NOT invoke `.sh` or `.py` wrapper scripts, and the bootable ESP payload for every fleet host MUST NOT exceed `150 MiB`.

#### Scenario: Shell or Python unit wrapper is rejected by generation audit

r[onix.onixos_fleet_services.zero_posix_closure.audit]
- GIVEN an OnixOS generation manifest inspected by `workflows/fleet-k8s-100x/onixos-gen-verify.ncl`
- WHEN any fleet unit `ExecStart` references a `.sh` or `.py` script or ESP size exceeds `150 MiB`
- THEN the workflow gate fails closed and refuses to emit a `PASS` manifest

### Requirement: Lattice workflow gates every fleet generation with BLAKE3 provenance

r[onix.onixos_fleet_services.lattice_gate] Every candidate OnixOS fleet generation MUST pass `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` and emit a BLAKE3-pinned `onixos-gen-manifest.json` before downstream ChaosControl simulation or host rollout.

#### Scenario: Passing verification emits a BLAKE3-pinned manifest

r[onix.onixos_fleet_services.lattice_gate.manifest]
- GIVEN a typechecked OnixOS fleet host closure passing unit, zero-POSIX, and ESP checks
- WHEN `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` completes
- THEN `onixos-gen-manifest.json` is written with a verifiable BLAKE3 digest of the closure metadata
