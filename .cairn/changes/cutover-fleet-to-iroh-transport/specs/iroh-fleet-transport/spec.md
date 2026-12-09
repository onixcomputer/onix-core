# Iroh Fleet Transport Cutover Specification Delta

## Purpose

Replace Tailscale IP addresses and HTTP whois proxies across Kiln Raft/RPC, Mantle CAS, Aspen/Molten QUIC mesh, Herdr, and `onix deploy` with cryptographic Iroh `EndpointId` identities and typed QUIC ALPNs, transitioning via dual-stack to Iroh-primary with Tailscale retained solely for operator break-glass access.

## ADDED Requirements

### Requirement: All fleet RPC and replication protocols authenticate by Iroh `EndpointId` and ALPN

r[onix.iroh_fleet_transport.endpoint_auth] Kiln Raft/RPC, Mantle CAS, Aspen/Molten QUIC mesh, Herdr, and `onix deploy` MUST authenticate every peer connection using cryptographic Ed25519 Iroh `EndpointId` allowlists and typed ALPN identifiers declared in `onixos/inventory.ncl` rather than Tailscale IP addresses or whois sidecars.

#### Scenario: Authorized peer connects over typed ALPN

r[onix.iroh_fleet_transport.endpoint_auth.allow]
- GIVEN two fleet nodes whose `EndpointId`s are listed in `onixos/inventory.ncl`
- WHEN a client dials `onix/kiln-rpc/v1` or `onix/mantle-cas/v1` over Iroh QUIC
- THEN the handshake succeeds and the server resolves peer identity directly from the verified `EndpointId`

#### Scenario: Unauthorized `EndpointId` is rejected fail-closed

r[onix.iroh_fleet_transport.endpoint_auth.reject]
- GIVEN a peer whose `EndpointId` is absent from the service's typed allowlist
- WHEN the peer attempts to connect on any fleet ALPN
- THEN the service rejects the connection at handshake without invoking application handlers

### Requirement: Fleet operates self-hosted `iroh-relay` and `iroh-dns`

r[onix.iroh_fleet_transport.self_hosted_relay] The fleet MUST run self-hosted `iroh-relay` and `iroh-dns` instances defined via `onixcomputer/onix-modules` `modules/iroh-fleet.ncl` so peer discovery and NAT traversal have zero dependency on third-party relays.

#### Scenario: Direct LAN path recovers when self-hosted relay is killed

r[onix.iroh_fleet_transport.self_hosted_relay.failover]
- GIVEN a 3-node fleet cohort with direct LAN routes and a self-hosted `iroh-relay`
- WHEN the relay node is killed or partitioned
- THEN existing and new peer sessions converge over direct QUIC paths within the cohort liveness bound

### Requirement: Cutover proceeds through a reversible dual-stack stage

r[onix.iroh_fleet_transport.dual_stack] Fleet services MUST support a dual-stack migration window where Iroh ALPN listeners run concurrently with existing Tailscale listeners until live Iroh peer health and ChaosControl gates pass.

#### Scenario: Dual-stack mode serves Iroh while preserving Tailscale fallback

r[onix.iroh_fleet_transport.dual_stack.coexist]
- GIVEN a host configured in dual-stack transport mode
- WHEN `kiln-fleet` and `mantle-cas` start
- THEN both Iroh ALPN endpoints and legacy Tailscale endpoints are reachable and `benchmarks/fleet-vs-k8s/run.nu` reports `dual_stack`

### Requirement: Post-cutover fleet dataplane has zero Tailscale dependency

r[onix.iroh_fleet_transport.zero_tailscale_dataplane] After Phase B cutover, Kiln Fleet, Mantle CAS, Aspen/Molten, Herdr, and `onix deploy` MUST remain fully functional with `tailscaled` stopped or absent; Tailscale MUST be restricted to operator break-glass ingress only.

#### Scenario: Fleet control plane stays healthy with `tailscaled` disabled

r[onix.iroh_fleet_transport.zero_tailscale_dataplane.liveness]
- GIVEN a post-cutover 3-node OnixOS fleet cohort with no Tailscale daemon running
- WHEN Kiln Raft elections, Mantle CAS closure fetches, and Molten Raft commits execute
- THEN all control-plane and data-plane operations succeed without referencing any `100.64.0.0/10` address
