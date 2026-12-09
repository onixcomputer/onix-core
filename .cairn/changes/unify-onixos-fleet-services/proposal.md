## Why

`onix-core` currently suffers from a NixOS/OnixOS split-brain across its core fleet control plane. `aspen2` is assembled as an OnixOS host via `onixos/inventory.ncl` and `flake-outputs/onixos.nix`, whereas `aspen1`, `aspen3`, and `britton-desktop` still configure Kiln Fleet, Mantle CAS, Herdr-Iroh, Aspen/Molten Raft, and Iroh transport (`iroh-ssh`, `iroh-dns`, `iroh-relay`) through legacy NixOS/Clan modules under `modules/` and `inventory/tags/`.

Maintaining two divergent configuration surfaces guarantees policy drift, blocks deterministic multi-host OnixOS cohort simulation in ChaosControl, and prevents `onix build` from producing a single BLAKE3-pinned, Mantle-backed closure for every physical fleet node. Unifying all fleet services as typed Nickel OnixOS modules—sourced upstream from `onixcomputer/onix-modules` under the Rising-Tide Mandate—eliminates split-brain before transport cutover and physical host migration.

## What Changes

- Adopt upstream typed Nickel OnixOS service modules from `onixcomputer/onix-modules` (`modules/iroh-fleet.ncl`, `modules/molten-node.ncl`, and fleet service contracts tracked in `onixcomputer/onix-modules/.cairn/changes/add-iroh-molten-fleet-modules/`).
- Define unified OnixOS service declarations and instance bindings in `onix-core` for:
  - **Kiln Fleet** (`kiln-fleet`, `kiln-fleet-agent` with `kiln-fleet-core` pure reconciler)
  - **Mantle Fleet** (`mantle-cas`, `mantle-rust-cache`, store root pinning)
  - **Herdr-Iroh** (`herdr-iroh`, `herdr-kiln` headless agent sessions)
  - **Aspen / Molten** (`molten-node` Raft QUIC cluster daemon + snapshot storage + ChaosControl guest probe hooks)
  - **Iroh Mesh** (`iroh-ssh`, `iroh-dns`, `iroh-relay` cryptographic `EndpointId` services)
- Enforce strict zero-POSIX/zero-Python hygiene (`.ncl` / `.nu` / Rust binaries only; zero `.sh` or `.py` service wrappers) and ESP budget (`<= 150 MiB`) across every generated OnixOS fleet closure.
- Wire evaluation and closure verification through the Lattice workflow gate `workflows/fleet-k8s-100x/onixos-gen-verify.ncl`, emitting a BLAKE3-pinned `onixos-gen-manifest.json`.

## Impact

- **Upstream Owners (Rising-Tide Mandate)**:
  - `onixcomputer/onix-modules`: owns reusable typed Nickel service modules (`modules/iroh-fleet.ncl`, `modules/molten-node.ncl`, `tests/iroh-molten-fleet.ncl`, `.cairn/changes/add-iroh-molten-fleet-modules/`).
  - `onixresearch/kiln`: owns `kiln-fleet` and `kiln-fleet-agent` binaries and systemd unit contracts.
  - `onixresearch/mantle`: owns `mantle-cas` / `mantle-fleet` CAS daemon and store-root closure tooling.
  - `brittonr/aspen`: owns `molten` Raft node binary and startup source-trust binding contracts.
- **Lattice Workflow Gate**: `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` (invokes `onix check` / `nickel typecheck`, `onix build <host> --inventory onixos/host/inventory.ncl --json`, unit/ESP/zero-POSIX audits, and emits `onixos-gen-manifest.json`).
- **Files**:
  - `onixos/inventory.ncl`, `onixos/services/{kiln-fleet,mantle-fleet,herdr-iroh,molten-node,iroh-fleet}.ncl`, `onixos/instances/{kiln-fleet,mantle-fleet,herdr-iroh,molten-node,iroh-fleet}.ncl`, `onixos/tests.ncl`
  - `benchmarks/fleet-vs-k8s/{contract,cohort,report-contract}.ncl`, `benchmarks/fleet-vs-k8s/run.nu`
- **Testing**:
  - `nickel typecheck` across all `onixos/services/*.ncl`, `onixos/instances/*.ncl`, and `onixos/tests.ncl`
  - `lattice import --check workflows/fleet-k8s-100x/onixos-gen-verify.ncl`
  - `onix build --dry-run --json <host>` for `aspen2`, `aspen1`, `aspen3`, and `britton-desktop`
  - `nu benchmarks/fleet-vs-k8s/run.nu` verifying honest fleet readiness reporting
