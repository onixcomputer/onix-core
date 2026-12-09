## Phase 1: Iroh Identity & ALPN Contracts

- [ ] [serial] Register canonical Iroh `EndpointId` identities and ALPN registry (`onix/kiln-raft/v1`, `onix/kiln-rpc/v1`, `onix/mantle-cas/v1`, `onix/molten-raft/v1`, `onix/herdr/v1`, `onix/deploy/v1`) in `onixos/inventory.ncl` via `onixcomputer/onix-modules` `modules/iroh-fleet.ncl` linked to r[onix.iroh_fleet_transport.endpoint_auth].
- [ ] [parallel] Deploy self-hosted `iroh-relay` and `iroh-dns` service instances in `onixos/instances/iroh-fleet.ncl` linked to r[onix.iroh_fleet_transport.self_hosted_relay].

## Phase 2: Dual-Stack Cutover Across Fleet Planes

- [ ] [parallel] Enable dual-stack Iroh listeners for `kiln-fleet` (Raft + RPC) and `mantle-cas` while keeping Tailscale bindings active for canary verification linked to r[onix.iroh_fleet_transport.dual_stack].
- [ ] [parallel] Wire `molten-node`, `herdr-iroh`, and `onix deploy` (`iroh-ssh`) to dial peer `EndpointId`s over Iroh QUIC ALPNs linked to r[onix.iroh_fleet_transport.endpoint_auth].

## Phase 3: Tailscale Break-Glass Demotion & Verification

- [ ] [serial] Verify zero-Tailscale Iroh-only liveness under `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` before removing Tailscale listeners from fleet services linked to r[onix.iroh_fleet_transport.zero_tailscale_dataplane].
- [ ] [serial] Remove Tailscale binds and `kiln-web-proxy-auth` from Kiln Fleet and Mantle CAS, verify `nu benchmarks/fleet-vs-k8s/run.nu` reports `iroh_primary`, and pass `cairn validate --strict` + `cairn gate` linked to r[onix.iroh_fleet_transport.zero_tailscale_dataplane].
