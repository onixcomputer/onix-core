# Native Zero-Nix OnixOS `systemd-host` Aspen Direct-Stream LAN Firewall Rule
# and `pi-branchfs` Agent Extension / Skill Provisioning.
#
# Parity target:
#   - inventory/tags/aspen-direct-stream.nix + inventory/tags/aspen-direct-stream.json
#   - modules/pi-branchfs/nixos.nix
#
# Enforces symmetric 5-host peer topology across `aspen1`, `aspen2`, `aspen3`,
# `britton-desktop`, and `britton-mac-pro`, opens UDP `:47923` strictly on
# physical LAN interfaces from `192.168.1.0/24` (never `tailscale0`, CGNAT
# `100.64.0.0/10`, or IPv6), and installs `branchfs` + `/etc/pi-branchfs/`
# manifests with a pure-Nushell symlink installer into
# `~/.pi/agent/{extensions/branchfs,skills/branchfs-workspaces}`.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r]*$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" v)
  in
  let is_rfc1918_cidr = fun v =>
    std.is_string v
    && !(std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\." v)
    && !(std.string.is_match "^0\\.0\\.0\\.0/" v)
    && (
      std.string.is_match "^192\\.168\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/(1[6-9]|2[0-9]|3[0-2])$" v
      || std.string.is_match "^10\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/([89]|1[0-9]|2[0-9]|3[0-2])$" v
      || std.string.is_match "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/(1[2-9]|2[0-9]|3[0-2])$" v
    )
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let Ipv4Cidr = std.contract.from_predicate is_rfc1918_cidr in

  let default_lan_interfaces = {
    aspen1 = ["enp191s0"],
    aspen2 = ["enp191s0"],
    aspen3 = ["eth0", "wlan0"],
    britton-desktop = ["enp13s0"],
    britton-mac-pro = ["end0"],
  }
  in
  let default_peers = {
    aspen1 = ["aspen2", "aspen3", "britton-desktop", "britton-mac-pro"],
    aspen2 = ["aspen1", "aspen3", "britton-desktop", "britton-mac-pro"],
    aspen3 = ["aspen1", "aspen2", "britton-desktop", "britton-mac-pro"],
    britton-desktop = ["aspen1", "aspen2", "aspen3", "britton-mac-pro"],
    britton-mac-pro = ["aspen1", "aspen2", "aspen3", "britton-desktop"],
  }
  in

  let _validate_settings_impl = fun cfg machine_name =>
    let ifaces =
      if std.record.has_field machine_name cfg.lan_interfaces then
        std.record.get machine_name cfg.lan_interfaces
      else
        []
    in
    let host_peers =
      if std.record.has_field machine_name cfg.peers then
        std.record.get machine_name cfg.peers
      else
        []
    in
    let asymmetric_peers =
      host_peers
      |> std.array.filter (fun peer =>
        let peer_list =
          if std.record.has_field peer cfg.peers then std.record.get peer cfg.peers else []
        in
        !(std.array.elem machine_name peer_list)
      )
    in
    if !(is_rfc1918_cidr cfg.lan_subnet) then
      'Error { message = "aspen-direct-stream: lan_subnet must be a valid RFC1918 IPv4 CIDR (Tailscale CGNAT 100.64.0.0/10 and 0.0.0.0/0 are forbidden)" }
    else if std.array.length ifaces == 0 || std.array.length host_peers == 0 then
      'Error { message = "aspen-direct-stream: machine '%{machine_name}' requires non-empty lan_interfaces and peers" }
    else if std.array.any (fun i => i == "tailscale0") ifaces then
      'Error { message = "aspen-direct-stream: lan_interfaces forbids tailscale0 (direct LAN only)" }
    else if fleet.has_duplicates ifaces then
      'Error { message = "aspen-direct-stream: lan_interfaces must not contain duplicates" }
    else if std.array.elem machine_name host_peers then
      'Error { message = "aspen-direct-stream: peers must not include self ('%{machine_name}')" }
    else if fleet.has_duplicates host_peers then
      'Error { message = "aspen-direct-stream: peers must not contain duplicates" }
    else if std.array.length asymmetric_peers > 0 then
      'Error { message = "aspen-direct-stream: peers must be symmetric; missing back-link from %{std.string.join ", " asymmetric_peers}" }
    else
      'Ok
  in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/aspen-direct-stream",
        description = "Zero-Nix native OnixOS Aspen LAN direct-stream UDP firewall rule (symmetric peer policy) and pi-branchfs agent extension/skill integration.",
        categories = ["networking", "aspen", "agents", "filesystem"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS nftables extra_input_rules for Aspen direct-stream UDP qualification and pure-Nushell pi-branchfs extension/skill installation.",
          },
        ],
      },
      packages = [
        "branchfs",
        "coreutils",
        "nushell",
        "pi-branchfs-assets",
      ],
      roles.host = {
        port
          | doc "Fixed UDP port admitted for Aspen direct-stream LAN runs."
          | onix.Port
          | default
          = 47923,
        lan_subnet
          | doc "RFC1918 LAN IPv4 CIDR permitted to send direct-stream UDP packets."
          | Ipv4Cidr
          | default
          = "192.168.1.0/24",
        lan_interfaces
          | doc "Per-host physical LAN interface allowlist (never tailscale0)."
          | { _ : Array SafeToken }
          | default
          = default_lan_interfaces,
        peers
          | doc "Symmetric per-host direct-stream peer graph."
          | { _ : Array SafeToken }
          | default
          = default_peers,
        pi_branchfs_enable
          | doc "Install branchfs binary and wire ~/.pi/agent/{extensions/branchfs,skills/branchfs-workspaces}."
          | Bool
          | default
          = true,
        pi_user
          | doc "User account receiving pi-branchfs extension and skill symlinks."
          | onix.UnixName
          | default
          = "brittonr",
        pi_group
          | doc "Primary group for pi_user."
          | onix.UnixName
          | default
          = "brittonr",
        pi_home
          | doc "Home directory for pi_user."
          | AbsolutePath
          | default
          = "/home/brittonr",
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _checked =
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let ifaces = std.record.get args.machine_name cfg.lan_interfaces in
      let host_peers = std.record.get args.machine_name cfg.peers in
      let nft_iface_set =
        "{ "
        ++ (ifaces |> std.array.map (fun i => "\"%{i}\"") |> std.string.join ", ")
        ++ " }"
      in
      let nft_rule =
        "iifname %{nft_iface_set} ip saddr %{cfg.lan_subnet} udp dport %{std.to_string cfg.port} counter accept comment \"aspen direct stream: LAN peers %{std.string.join " " host_peers}\""
      in

      let pi_branchfs_sync_nu = m%"
        #!%{p.nushell}/bin/nu
        let home = %{nu_quote cfg.pi_home}
        let ext_dir = ($home | path join ".pi" "agent" "extensions")
        let skill_dir = ($home | path join ".pi" "agent" "skills" "branchfs-workspaces")
        let assets = %{nu_quote p."pi-branchfs-assets"}
        mkdir $ext_dir
        mkdir $skill_dir
        ^%{p.coreutils}/bin/ln -sfn ($assets | path join "extension") ($ext_dir | path join "branchfs")
        ^%{p.coreutils}/bin/ln -sfn ($assets | path join "skill" "SKILL.md") ($skill_dir | path join "SKILL.md")
      "% in

      let pi_units =
        if cfg.pi_branchfs_enable then
          {
            "pi-branchfs-sync.service" = {
              sections = {
                Unit = {
                  Description = "Link pi-branchfs extension and skill into %{cfg.pi_user}'s agent directory",
                  After = "local-fs.target",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  User = cfg.pi_user,
                  Group = cfg.pi_group,
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/pi-branchfs/sync.nu",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      {
        output.host = {
          packages =
            (if cfg.pi_branchfs_enable then [p.branchfs, p.nushell] else []),
          firewall = {
            enable = true,
            extra_input_rules = [nft_rule],
          },
          files =
            if cfg.pi_branchfs_enable then
              {
                "pi-branchfs/sync.nu" = { text = pi_branchfs_sync_nu, mode = "0755" },
              }
            else
              {},
          units = pi_units,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        branchfs = "/nix/store/00000000000000000000000000000000-branchfs",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        "pi-branchfs-assets" = "/nix/store/00000000000000000000000000000000-pi-branchfs-assets",
      }
      in
      let run_host = fun mname =>
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-direct-stream",
              role_name = 'host,
              instance_name = "aspen-direct-stream",
              machine_name = mname,
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let aspen1_out = run_host "aspen1" in
      let aspen2_out = run_host "aspen2" in
      let aspen3_out = run_host "aspen3" in
      let desktop_out = run_host "britton-desktop" in
      let mac_pro_out = run_host "britton-mac-pro" in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let aspen2 = aspen2_out.host | onix.host.HostOutput in
      let aspen3 = aspen3_out.host | onix.host.HostOutput in
      let desktop = desktop_out.host | onix.host.HostOutput in
      let mac_pro = mac_pro_out.host | onix.host.HostOutput in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials desktop_out,
        credentials.assert_zero_clan_vars aspen1_out,
        credentials.assert_zero_clan_vars aspen2_out,
        credentials.assert_zero_clan_vars aspen3_out,
        credentials.assert_zero_clan_vars desktop_out,
        credentials.assert_zero_clan_vars mac_pro_out,

        # Exact 5-host symmetric LAN UDP :47923 firewall rules (including britton-mac-pro & aspen2)
        aspen1.firewall.extra_input_rules
        == ["iifname { \"enp191s0\" } ip saddr 192.168.1.0/24 udp dport 47923 counter accept comment \"aspen direct stream: LAN peers aspen2 aspen3 britton-desktop britton-mac-pro\""],
        aspen2.firewall.extra_input_rules
        == ["iifname { \"enp191s0\" } ip saddr 192.168.1.0/24 udp dport 47923 counter accept comment \"aspen direct stream: LAN peers aspen1 aspen3 britton-desktop britton-mac-pro\""],
        aspen3.firewall.extra_input_rules
        == ["iifname { \"eth0\", \"wlan0\" } ip saddr 192.168.1.0/24 udp dport 47923 counter accept comment \"aspen direct stream: LAN peers aspen1 aspen2 britton-desktop britton-mac-pro\""],
        desktop.firewall.extra_input_rules
        == ["iifname { \"enp13s0\" } ip saddr 192.168.1.0/24 udp dport 47923 counter accept comment \"aspen direct stream: LAN peers aspen1 aspen2 aspen3 britton-mac-pro\""],
        mac_pro.firewall.extra_input_rules
        == ["iifname { \"end0\" } ip saddr 192.168.1.0/24 udp dport 47923 counter accept comment \"aspen direct stream: LAN peers aspen1 aspen2 aspen3 britton-desktop\""],

        # pi-branchfs extension/skill wiring
        std.array.elem mock_packages.branchfs desktop.packages,
        std.record.has_field "pi-branchfs-sync.service" desktop.units,
        std.record.has_field "pi-branchfs-sync.service" mac_pro.units,

        # Negative contract tests (symmetry, tailscale0 ban, self-peer ban, Tailscale CGNAT/0.0.0.0 subnet ban, unknown host)
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { peers | force = { aspen1 = ["aspen3"], aspen3 = [], britton-desktop = ["aspen3"] } }) "britton-desktop")
          "peers must be symmetric",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_interfaces | force = { britton-desktop = ["tailscale0"] } }) "britton-desktop")
          "forbids tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { peers | force = { britton-mac-pro = ["britton-mac-pro"] } }) "britton-mac-pro")
          "must not include self",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "100.64.0.0/10" }) "britton-mac-pro")
          "RFC1918 IPv4 CIDR",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "0.0.0.0/0" }) "britton-mac-pro")
          "RFC1918 IPv4 CIDR",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "192.168.1.0/8" }) "britton-mac-pro")
          "RFC1918 IPv4 CIDR",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "192.168.1.0/15" }) "britton-mac-pro")
          "RFC1918 IPv4 CIDR",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "172.16.0.0/11" }) "britton-mac-pro")
          "RFC1918 IPv4 CIDR",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "10.0.0.0/7" }) "britton-mac-pro")
          "RFC1918 IPv4 CIDR",
        onix.testing.assert_ok
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "192.168.0.0/16" }) "britton-mac-pro"),
        onix.testing.assert_ok
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "172.16.0.0/12" }) "britton-mac-pro"),
        onix.testing.assert_ok
          (_validate_settings_impl (plain_defaults & { lan_subnet | force = "10.0.0.0/8" }) "britton-mac-pro"),
        onix.testing.assert_error_contains
          (_validate_settings_impl plain_defaults "unknown-host")
          "requires non-empty lan_interfaces and peers",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
