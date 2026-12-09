## Why

All core fleet control-plane and data-plane traffic currently depends on Tailscale (`100.110.43.11`, `tailscaled.service`, `kiln-web-proxy-auth.service`, `mantle-cas-http.service` bound to `%tailscale0`). Tailscale introduces an external third-party coordination dependency, forces IP-based allowlists and HTTP whois proxies for peer authentication, and cannot be simulated deterministically inside an air-gapped ChaosControl hypervisor cohort.

Replacing Tailscale IPs and whois authentication with cryptographic Iroh `EndpointId` (Ed25519) identities and typed QUIC ALPNs across Kiln Raft/RPC, Mantle CAS, Aspen/Molten QUIC mesh, Herdr, and `onix deploy` delivers zero-trust peer authentication at the transport layer, sub-millisecond direct LAN/QUIC hole-punching with self-hosted `iroh-relay` fallback, and full deterministic testability under ChaosControl.

## What Changes

- Migrate fleet service transports from Tailscale IP + whois proxy authentication to Iroh `EndpointId` + per-protocol ALPNs in two phases:
  - **Phase A (Dual-Stack)**: Enable Iroh listeners and peer allowlists alongside existing Tailscale listeners for Kiln Raft/RPC (`onix/kiln-raft/v1`, `onix/kiln-rpc/v1`), Mantle CAS (`onix/mantle-cas/v1`), Aspen/Molten QUIC mesh (`onix/molten-raft/v1`), Herdr (`onix/herdr/v1`), and `onix deploy` (`iroh-ssh` / `onix/deploy/v1`).
  - **Phase B (Iroh-Primary, Tailscale Break-Glass Only)**: Switch all fleet RPC, CAS replication, consensus, and deploy paths to Iroh-only; demote `tailscaled` to operator break-glass ingress only (zero fleet control-plane dependency, verified by ChaosControl zero-Tailscale liveness invariant).
- Register every physical host's and cohort VM's canonical Iroh `EndpointId` in `onixos/inventory.ncl` using upstream `onixcomputer/onix-modules` `modules/iroh-fleet.ncl`.
- Gate transport readiness and zero-Tailscale liveness through Lattice workflows `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` and `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl`.

## Impact

- **Upstream Owners (Rising-Tide Mandate)**:
  - `onixcomputer/onix-modules`: owns `modules/iroh-fleet.ncl` (`iroh-relay`, `iroh-dns`, `iroh-ssh`, `EndpointId` peer registry).
  - `onixresearch/kiln`: owns Kiln Raft/RPC Iroh ALPN transport and `EndpointId` authorization (replacing `kiln-web-proxy-auth` Tailscale whois).
  - `onixresearch/mantle`: owns Mantle CAS Iroh peer replication (`onix/mantle-cas/v1`).
  - `brittonr/aspen`: owns Molten Raft QUIC transport over Iroh (`molten-raft-runtime`).
- **Lattice Workflow Gate**: `workflows/fleet-k8s-100x/onixos-gen-verify.ncl` and `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` (zero-Tailscale Iroh-only liveness invariant).
- **Files**:
  - `onixos/inventory.ncl`, `onixos/services/iroh-fleet.ncl`, `onixos/instances/{iroh-fleet,kiln-fleet,mantle-fleet,molten-node,herdr-iroh}.ncl`
  - `benchmarks/fleet-vs-k8s/{contract,cohort,report-contract}.ncl`, `benchmarks/fleet-vs-k8s/run.nu`
- **Testing**:
  - `nickel typecheck` verifying every peer `EndpointId` and ALPN contract
  - ChaosControl zero-Tailscale liveness gate (`workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl`)
  - Live Iroh peer connectivity and Tailscale-dependency audit via `nu benchmarks/fleet-vs-k8s/run.nu`
