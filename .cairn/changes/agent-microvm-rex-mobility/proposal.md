## Why

`rex-niri pour --migrate` handles bare-metal agent migration by quiescing and resuming conversations, but cannot preserve live in-flight processes (running `cargo build`, dev servers, open PTYs, or mid-turn model/tool execution). Packaging an agent workspace as a lightweight Cloud Hypervisor microVM with embedded Rex and Tailscale makes the entire running workspace movable via Kiln's `move-running-guest-workloads` checkpoint/restore path.

## What Changes

- Define a declarative NixOS Cloud Hypervisor guest profile (`molten-agent-guest`) in `onix-core`:
  - Embedded `rex.service` (with `restartIfChanged = false`, `stopIfChanged = false`, and `resume.trust.{agy,omp,claude}`) + `rex-tailscale-serve`
  - Dedicated Tailscale node identity so desktop/Android Rex clients reconnect transparently after guest restore on another host
  - Pre-wired shared tailnet caches (`kache`, `sccache`, `niks3`, RustFS) and `kiln` MCP/CLI credentials
  - Deterministic Cloud Hypervisor CPU/device compatibility profile matching `britton-desktop`, `aspen1`, and `aspen3` for `move-running-guest-workloads` admission.
- Add `rex-niri pour --guest-move <vm> <target-host>` bridge invoking `kiln_placement_guest_move_plan` / `_submit`.

## Impact

- **Dependencies**: `rex-agent-continuity-and-rio-ux` (in `onix-core`) and `move-running-guest-workloads` + `orchestrate-zero-downtime-host-drain` (in `onixresearch/kiln`).
- **Files**: `modules/cloud-hypervisor-vm/`, `inventory/tags/molten-raft-cohort-host.nix`, `pkgs/rex-niri/`, `flake-outputs/`.
- **Testing**: NixOS VM image evaluation + compatibility profile check + two-host KVM pause/checkpoint/restore qualification with live Rex reconnect.
