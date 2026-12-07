# Daily-driver fleet — source of truth for cross-device continuity.
#
# Tailscale addresses are pinned here because the live tailnet keeps stale
# devices under the bare names (`aspen2`, `aspen3`), so the generated
# ~/.ssh/tailscale_hosts aliases for those names point at offline nodes.
#
# Consumed by:
#   ssh.nix       (via ssh.ncl: HostName/HostKeyAlias for fleet hosts)
#   fleet-cli.nix (fx / fleet-attach targets, onix-doctor peers + thresholds)
#
# Workflow:
#   1. Edit this file
#   2. Run: nickel export inventory/home-profiles/brittonr/base/fleet.ncl
#   3. Commit .ncl
let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

# Tailscale assigns IPv4 addresses from the CGNAT range 100.64.0.0/10.
let TailscaleIpv4 =
  std.contract.from_validator (match {
    value if std.is_string value
      && std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])$" value => 'Ok,
    _ => 'Error { message = "must be a Tailscale IPv4 address in 100.64.0.0/10" },
  }
  )
in

let Percent =
  std.contract.from_validator (match {
    value if std.is_number value && value > 0 && value <= 100 => 'Ok,
    _ => 'Error { message = "must be a number in (0, 100]" },
  }
  )
in

let FleetHost = {
  tailscaleIp | doc "Live Tailscale IPv4 of the host" | TailscaleIpv4,
  hostKeyAlias
    | doc "known_hosts name that verifies the host key on every route (*.clan is covered by the Clan SSH CA)"
    | NonEmpty,
  sessionUser | doc "Account that owns the host's persistent Herdr sessions" | NonEmpty | default = "brittonr",
}
in

{
  hosts | { _ : FleetHost } = {
    britton-desktop = { tailscaleIp = "100.110.43.11", hostKeyAlias = "britton-desktop.clan" },
    aspen1 = { tailscaleIp = "100.100.103.95", hostKeyAlias = "aspen1.clan" },
    aspen2 = { tailscaleIp = "100.82.25.30", hostKeyAlias = "aspen2.clan" },
    aspen3 = { tailscaleIp = "100.108.13.4", hostKeyAlias = "aspen3.clan" },
    # No Clan host certificate; the fleet's known_hosts lists the bare name.
    britton-mac-pro = { tailscaleIp = "100.106.23.67", hostKeyAlias = "britton-mac-pro" },
    # Darwin, no Clan certificate; keeps the existing mDNS known_hosts entry
    # valid while routing over the tailnet.
    britton-air = { tailscaleIp = "100.70.100.40", hostKeyAlias = "britton-air.local" },
  },

  doctor | {
    underclassUrl | NonEmpty,
    diskWarnPercent | Percent,
    zfsFragWarnPercent | Percent,
    swapWarnMiB | Number,
    memAvailableWarnPercent | Percent,
  } = {
    underclassUrl = "http://127.0.0.1:8080/v1/models",
    diskWarnPercent = 80,
    zfsFragWarnPercent = 75,
    swapWarnMiB = 4096,
    memAvailableWarnPercent = 10,
  },
}
