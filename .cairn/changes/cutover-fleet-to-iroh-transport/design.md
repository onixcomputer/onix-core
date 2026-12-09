## Context

`britton-desktop` already runs `iroh-ssh.service` and `herdr-iroh.service`, proving Iroh's operational ergonomics on the home LAN, while `kiln-fleet.service` (`100.110.43.11:8095`) and `mantle-cas-http.service` (`100.110.43.11:7780`) still bind exclusively to `tailscale0` and rely on Tailscale peer identity (`kiln-web-proxy-auth.service`). Meanwhile, Aspen/Molten VMs communicate over routed static LAN subnets (`10.200.x.0/24`) without transport-layer identity outside Molten's own application framing.

Cutting over to Iroh `EndpointId` + ALPNs unifies authentication and encrypted QUIC transport across all five fleet planes while keeping Tailscale strictly as an out-of-band operator break-glass path.

## Decisions

### Decision: Dual-Stack Cutover Before Tailscale Demotion

**Choice:** Execute cutover in two gated stages: (1) dual-stack where Iroh ALPN endpoints come online alongside Tailscale and carry canary traffic, followed by (2) Iroh-primary cutover where Tailscale bindings are removed from Kiln Fleet, Mantle CAS, Molten, Herdr, and `onix deploy`, leaving `tailscaled` solely for human break-glass SSH/UI access.

**Rationale:** Prevents fleet lockouts during migration. If an Iroh relay or NAT traversal issue surfaces during Phase A, Tailscale remains intact; Phase B is only permitted after ChaosControl proves Iroh-only liveness under relay kill and asymmetric partition faults.

### Decision: Explicit ALPN Registry and `EndpointId` Allowlists in Nickel

**Choice:** Declare canonical ALPN strings (`onix/kiln-raft/v1`, `onix/kiln-rpc/v1`, `onix/mantle-cas/v1`, `onix/molten-raft/v1`, `onix/herdr/v1`, `onix/deploy/v1`) and authorized peer `EndpointId`s in `onixcomputer/onix-modules` (`modules/iroh-fleet.ncl`) and bind them per host in `onixos/inventory.ncl`.

**Rationale:** Eliminates IP-based firewall drift and Tailscale whois sidecars (`kiln-web-proxy-auth`). Every connection is mutually authenticated via Ed25519 keys verified at the QUIC handshake.

### Decision: Self-Hosted `iroh-relay` and `iroh-dns` Inside the Fleet

**Choice:** Run fleet-owned `iroh-relay` and `iroh-dns` instances declared via `modules/iroh-fleet.ncl`, with direct LAN discovery preferred and self-hosted relay as deterministic fallback.

**Rationale:** Removes external SaaS relay dependency and allows ChaosControl to inject deterministic relay-kill faults in `gate-onixos-fleet-in-chaoscontrol`.

## Risks / Trade-offs

- **Key rotation operational discipline:** Rotating a host's Iroh secret key changes its `EndpointId` and requires an atomic `onixos/inventory.ncl` update across peers. Mitigated by storing Iroh host keys in `sops` / Clan vars and supporting dual-key overlap windows in `modules/iroh-fleet.ncl`.
- **NAT/firewall edge cases across remote laptops (`britton-air`):** Remote nodes traverse NAT via self-hosted `iroh-relay`. Mitigated by keeping Tailscale as read-only/operator break-glass ingress rather than deleting `tailscaled` from human workstations.
