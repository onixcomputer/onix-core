## Context

Today `onixos/inventory.ncl` projects NixOS machines from `inventory/core/machines.ncl` and assembles `aspen2`, while `aspen1`, `aspen3`, and `britton-desktop` remain on Clan/NixOS. Meanwhile, core fleet daemons—Kiln Fleet (`kiln-fleet.service`), Mantle CAS (`mantle-cas-http.service`), Herdr-Iroh (`herdr-iroh.service`), Iroh SSH (`iroh-ssh.service`), and Aspen/Molten (`cloud-hypervisor-molten-vm-*`)—are configured via separate NixOS modules with ad-hoc systemd overrides and inconsistent secret/network conventions.

To achieve the 100x-Better-Than-K8s target (single-binary typed control plane, `<100 MiB` RSS per control-plane service, deterministic ChaosControl simulation, and zero-downtime convergence), every fleet service must be expressed once in typed Nickel contracts shared between physical OnixOS hosts and ChaosControl guest images.

## Decisions

### Decision: Upstream Reusable Fleet Modules in `onixcomputer/onix-modules`

**Choice:** Author reusable typed Nickel service modules (`modules/iroh-fleet.ncl`, `modules/molten-node.ncl`, and companion fleet unit contracts) in `onixcomputer/onix-modules`, and instantiate them in `onix-core` under `onixos/instances/`.

**Rationale:** Honors the Rising-Tide Mandate—downstream consumers (`onix-core`, `chaoscontrol` guest profiles, `aspen` cohorts) import the exact same contract definitions instead of duplicating Nix/Nickel glue. Contract drift between physical hosts and ChaosControl VMs becomes a compile-time Nickel typecheck failure.

### Decision: Single-Source Machine Inventory Projection

**Choice:** Continue projecting physical host facts (`system`, `tags`, `addresses`, `deploy`) from `inventory/core/machines.ncl` into `onixos/inventory.ncl` while adding typed `iroh_endpoint_id` and fleet role bindings per machine.

**Rationale:** Eliminates duplicate host records during the phased cutover from Clan/NixOS to OnixOS so both existing operational tools and new OnixOS builds agree on every host's identity and role.

### Decision: Zero-POSIX Unit Activation and Mantle Closure Pinning

**Choice:** All unified OnixOS fleet units invoke Rust or Nushell entrypoints directly (zero `.sh` or `.py` exec scripts) and publish their closure manifest through `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` with a BLAKE3 digest and strict `<= 150 MiB` ESP budget check.

**Rationale:** Eliminates shell-script quoting/PATH non-determinism across physical hosts and ChaosControl deterministic KVM guests, and guarantees every deployable generation is content-addressed before leaving CI.

## Risks / Trade-offs

- **Transitional dual maintenance:** Until `cutover-physical-hosts-to-onixos` completes for `aspen1`, `aspen3`, and `britton-desktop`, legacy Clan modules remain in `modules/` for rollback safety. Mitigated by freezing new feature work in legacy Clan modules and gating all new fleet service changes on `onixos-gen-verify.ncl`.
- **Upstream lockstep:** Pinning `onix-modules`, `kiln`, `mantle`, and `aspen` revisions requires explicit flake input updates. Mitigated by positive and negative Nickel contract tests in both `onix-modules` and `onix-core`.
