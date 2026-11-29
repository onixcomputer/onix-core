## Context

Measured on 2026-11-29:

| Host | LAN interface | IPv4 | Assignment |
| --- | --- | --- | --- |
| britton-desktop | `enp13s0` (onboard) | 192.168.1.252/24 | DHCP |
| aspen1 | `enp191s0` (onboard RTL8126) | 192.168.1.239/24 | DHCP |
| aspen3 | `eth0` (USB r8152 dongle, ID_NET_NAME `eth0`) | 192.168.1.132/24 | DHCP, metric 100 |
| aspen3 | `wlan0` | 192.168.1.230/24 | DHCP, metric 600 |

Every host's default route and LAN route carry `proto dhcp`. `tailscale0` is already in `trustedInterfaces` on all three (`modules/tailscale`), so a tailnet path needs no grant. aspen3 has `arp_ignore = 0` and two interfaces on the same subnet, so a peer may resolve 192.168.1.132 to `wlan0`'s MAC and deliver the stream there.

## Decisions

### 1. Subnet sources, interface-pinned

**Choice:** Accept `ip saddr 192.168.1.0/24 udp dport 47923` only when `iifname` is one of the host's LAN interfaces.

**Rationale:** All three hosts lease their LAN addresses. An exact-address rule (the runbook's `ip saddr 192.168.1.132`) silently drops the run after a lease moves and needs a redeploy to recover; the subnet rule survives lease changes. The interface pin keeps the grant off `tailscale0`, docker bridges, `br-tbt` and any future uplink. Aspen authenticates the peer's EndpointId, peer context and generation, and rate-limits sources, before protected work, so admitting the whole LAN exposes only a qualification listener's handshake surface.

**Rejected:** Exact peer addresses (DHCP drift; would need DHCP reservations first). `networking.firewall.interfaces.<if>.allowedUDPPorts` (cannot restrict sources). Opening the port globally (would include every interface).

### 2. A tag with a JSON policy

**Choice:** `inventory/tags/aspen-direct-stream.nix` reads `aspen-direct-stream.json`, like `thunderbolt-link` and `vllm-cluster-network`.

**Rationale:** Three hosts share one port and subnet; per-host data (interfaces, peers) sits in one reviewable file. Peers name the runs that need the grant, appear in the rule comment, and are asserted symmetric.

### 3. aspen3 lists `eth0` and `wlan0`

**Choice:** Admit both. **Rationale:** ARP flux can deliver eth0's address on wlan0. Both are the same LAN.

## Risks

- aspen3's `eth0` is a USB dongle named by the kernel. Another USB NIC can take `eth0`, or a replacement dongle can get another name; the grant then misses and the run fails closed. Check `ip -br link` on aspen3 before a run.
- A host that moves to another subnet loses the grant.
- Any LAN device can reach the port; see Decision 1.

## Verification Plan

- Evaluate `networking.firewall.extraInputRules` for each host; build the three toplevels, which runs nftables `checkRuleset`.
- After the switch: `nft list chain inet nixos-fw input-allow` shows the rule on each host; the rule's counter rises during a run.
