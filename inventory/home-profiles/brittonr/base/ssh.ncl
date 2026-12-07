# SSH settings — source of truth for SSH policy and explicit routing overrides.
# Tailscale addresses are discovered at runtime by tailscale-ssh-sync. Fleet
# hosts (fleet.ncl) pin theirs here instead: ssh_config keeps the first value
# it reads, and these blocks precede the generated ~/.ssh/tailscale_hosts,
# whose bare `aspen2`/`aspen3` aliases name stale offline devices.
#
# Consumed by: ssh.nix (home-manager programs.ssh.settings)
# Validated at `ncl export` time — bad hostnames, missing identity
# files, and typos fail immediately.
#
# Workflow:
#   1. Edit this file
#   2. Run: ncl export inventory/home-profiles/brittonr/base/ssh.ncl
#   3. Commit .ncl
let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

let PositiveInt =
  std.contract.from_validator (match {
    value if std.is_number value && std.number.is_integer value && value > 0 => 'Ok,
    _ => 'Error { message = "must be a positive integer" },
  }
  )
in

let ControlMaster =
  std.contract.from_validator (match {
    value if std.is_string value && std.array.elem value ["yes", "no", "ask", "auto", "autoask"] => 'Ok,
    _ => 'Error { message = "must be one of yes, no, ask, auto, autoask" },
  }
  )
in

let MatchBlock = {
  hostname | NonEmpty | optional,
  user | NonEmpty | optional,
  identityFile | NonEmpty | optional,
  identitiesOnly | Bool | optional,
  hostKeyAlias | NonEmpty | optional,
  addKeysToAgent | NonEmpty | optional,
  compression | Bool | optional,
  forwardAgent | Bool | optional,
  serverAliveInterval | PositiveInt | optional,
  serverAliveCountMax | PositiveInt | optional,
  controlMaster | ControlMaster | optional,
  controlPersist | NonEmpty | optional,
  controlPath | NonEmpty | optional,
}
in

let fleet = (import "./fleet.ncl").hosts in

{
  # Every connection multiplexes (instant repeat ssh/scp/herdr --remote) and
  # detects a dead path within ~90 s, so Wi-Fi roaming drops a stale session
  # instead of hanging it. The control socket directory is created by ssh.nix.
  defaults | {
    addKeysToAgent | NonEmpty,
    compression | Bool,
    forwardAgent | Bool,
    serverAliveInterval | PositiveInt,
    serverAliveCountMax | PositiveInt,
    controlMaster | ControlMaster,
    controlPersist | NonEmpty,
    controlPath | NonEmpty,
  } = {
    addKeysToAgent = "yes",
    compression = true,
    forwardAgent = true,
    serverAliveInterval = 30,
    serverAliveCountMax = 3,
    controlMaster = "auto",
    controlPersist = "10m",
    controlPath = "~/.ssh/control/%C",
  },

  identityFile | NonEmpty = "~/.ssh/framework",

  hosts | { _ : MatchBlock } =
    # Tailnet route plus a route-independent host key name for each fleet host.
    (
      fleet
      |> std.record.map (fun _name host => { hostname = host.tailscaleIp, hostKeyAlias = host.hostKeyAlias })
    )
    & {
      "github.com" = {
        hostname = "github.com",
        user = "git",
      },
      "git.clan.lol" = {
        hostname = "git.clan.lol",
        user = "gitea",
      },
      "gitlab.com" = {
        hostname = "gitlab.com",
        user = "git",
      },
      "britton-air" = {
        user = "brittonr",
      },
      "britton-desktop" = {
        user = "brittonr",
      },
      "bonsai" = {
        user = "brittonr",
      },
      "aspen3" = {
        user = "root",
      },
      "britton-gpd" = {
        user = "brittonr",
      },
    },
}
