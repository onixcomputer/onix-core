## Why

Aspen's two-host direct-stream run needs UDP 47923 between britton-desktop and aspen3, and the Kiln/Cloud Hypervisor migration run needs the same port between aspen1 and aspen3. Aspen's runbook (`docs/direct-lan-streaming.md`, "Two-host mode and runbook") opens it with a hand-added `nft` rule on britton-desktop only. That rule is lost on the next switch or reboot, admits a single DHCP address, and is not reviewable alongside the rest of the host policy.

## What Changes

- Add an `aspen-direct-stream` inventory tag with its policy in `inventory/tags/aspen-direct-stream.json`: the port, the LAN subnet, each host's LAN interfaces and its peers.
- The tag appends one `networking.firewall.extraInputRules` grant: UDP 47923 from `192.168.1.0/24`, IPv4 only, on the host's LAN interfaces only.
- Assign the tag to aspen1, aspen3 and britton-desktop; register it in `inventory/core/contracts.ncl`.
- Assert that every tagged host declares LAN interfaces and peers, and that peers are symmetric.

## Impact

- **Files**: `inventory/tags/aspen-direct-stream.{nix,json}`, `inventory/core/contracts.ncl`, `inventory/core/machines.ncl`.
- **Risk**: Every LAN host, not only the named peers, can send UDP to port 47923 on the three hosts. Aspen authenticates the peer (Iroh EndpointId, peer context and generation) before any protected operation, and its receive gate rate-limits sources, so the grant exposes only the QUIC handshake surface of a listener that is running for a qualification. Nothing listens on the port otherwise.
- **Non-goals**: Do not open the port on `tailscale0` (already a trusted interface), docker bridges, the USB4 link or any WAN path; do not admit IPv6; do not correct the stale `addresses.lan` for aspen3 in `machines.ncl`.
- **Testing**: Evaluate and build the three toplevels (nftables `checkRuleset` validates the ruleset at build time); after deploy, list `inet nixos-fw input-allow` on each host.
