# Native Zero-Nix OnixOS `systemd-host` Cloud Hypervisor Host.
#
# Parity target:
#   - inventory/tags/cloud-hypervisor-host.nix
#   - inventory/tags/cloud-hypervisor-host.json
#
# Reusable across `britton-desktop` (`172.16.0.0/24`, `enp13s0`), `aspen1`
# (`172.16.1.0/24`, `enp191s0`), and `aspen3` (`172.16.2.0/24`, `eth0`).
#
# Provides:
#   - `kvm-amd` and `tun` kernel modules + IPv4 forwarding sysctls
#   - `cloud-hypervisor-network.service`: pure-Nushell `br-chv` bridge +
#     legacy `tap0` setup/teardown
#   - `dnsmasq.service`: DHCP-only on `br-chv` (`port=0`, no DNS egress)
#   - nftables `inet cloud-hypervisor-forward` and `ip cloud-hypervisor-nat`
#     isolation tables (guests reach DHCP and NTP egress only unless explicitly
#     admitted via `extra_forward_rules`)
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" v)
  in
  let is_ipv4_prefix3 = fun v =>
    std.is_string v
    && std.string.is_match "^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" v
  in
  let is_mac = fun v =>
    std.is_string v && std.string.is_match "^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$" v
  in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let Ipv4Prefix3 = std.contract.from_predicate is_ipv4_prefix3 in
  let MacAddr = std.contract.from_predicate is_mac in

  let HostNetSpec = {
    vm_prefix | Ipv4Prefix3,
    lan_interface | SafeToken,
  }
  in
  let default_hosts = {
    britton-desktop = {
      vm_prefix = "172.16.0",
      lan_interface = "enp13s0",
    },
    aspen1 = {
      vm_prefix = "172.16.1",
      lan_interface = "enp191s0",
    },
    aspen3 = {
      vm_prefix = "172.16.2",
      lan_interface = "eth0",
    },
  }
  in

  let resolve_host = fun cfg machine_name =>
    if cfg.vm_prefix != "" && cfg.lan_interface != "" then
      { vm_prefix = cfg.vm_prefix, lan_interface = cfg.lan_interface }
    else if std.record.has_field machine_name cfg.hosts then
      let entry = std.record.get machine_name cfg.hosts in
      {
        vm_prefix = if cfg.vm_prefix != "" then cfg.vm_prefix else entry.vm_prefix,
        lan_interface = if cfg.lan_interface != "" then cfg.lan_interface else entry.lan_interface,
      }
    else
      null
  in

  let _validate_settings_impl = fun cfg machine_name =>
    let resolved = resolve_host cfg machine_name in
    if !(is_safe_token cfg.bridge) then
      'Error { message = "cloud-hypervisor-host: bridge must be a non-empty interface name" }
    else if resolved == null then
      'Error { message = "cloud-hypervisor-host: machine '%{machine_name}' not found in hosts map and no explicit vm_prefix/lan_interface set" }
    else if !(is_ipv4_prefix3 resolved.vm_prefix) then
      'Error { message = "cloud-hypervisor-host: vm_prefix must be three IPv4 octets (e.g. 172.16.0)" }
    else if resolved.lan_interface == "tailscale0" then
      'Error { message = "cloud-hypervisor-host: lan_interface must be a physical LAN interface, not tailscale0" }
    else if !(is_mac cfg.legacy_guest_mac) then
      'Error { message = "cloud-hypervisor-host: legacy_guest_mac must be a valid MAC address" }
    else
      'Ok
  in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/cloud-hypervisor-host",
        description = "Zero-Nix native OnixOS Cloud Hypervisor host: kvm-amd/tun modules, br-chv + tap0 bridge setup, DHCP-only dnsmasq, and nftables guest isolation/NTP-masquerade tables.",
        categories = ["virtualization", "networking", "security"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host bridge/TAP setup, DHCP-only dnsmasq, kernel modules, sysctls, and nftables isolation tables.",
          },
        ],
      },
      packages = [
        "cloud-hypervisor",
        "dnsmasq",
        "iproute2",
        "nushell",
      ],
      roles.host = {
        bridge
          | doc "Host bridge name attaching all Cloud Hypervisor guest TAPs."
          | SafeToken
          | default
          = "br-chv",
        tap_user
          | doc "Account owning the legacy RedoxOS tap0 interface."
          | onix.UnixName
          | default
          = "brittonr",
        legacy_tap
          | doc "Legacy RedoxOS TAP device name attached to bridge."
          | SafeToken
          | default
          = "tap0",
        legacy_guest_mac
          | doc "DHCP reservation MAC address for the legacy RedoxOS guest."
          | MacAddr
          | default
          = "52:54:00:12:34:56",
        vm_prefix
          | doc "Optional explicit /24 prefix override (e.g. 172.16.2); empty uses hosts.<machine_name>."
          | String
          | default
          = "",
        lan_interface
          | doc "Optional explicit physical LAN interface override; empty uses hosts.<machine_name>."
          | String
          | default
          = "",
        hosts
          | doc "Per-machine VM subnet prefix and physical LAN interface topology."
          | { _ : HostNetSpec }
          | default
          = default_hosts,
        kvm_module
          | doc "KVM kernel module to load (kvm-amd on AMD hosts)."
          | SafeToken
          | default
          = "kvm-amd",
        extra_dhcp_hosts
          | doc "Additional dnsmasq dhcp-host reservation lines (e.g. '<mac>,<ip>')."
          | Array SafeToken
          | default
          = [],
        extra_forward_rules
          | doc "Additional nftables allow rules appended inside chain guest-allow of inet cloud-hypervisor-forward."
          | Array String
          | default
          = [],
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
      let resolved = resolve_host cfg args.machine_name in
      let prefix = resolved.vm_prefix in
      let lan_iface = resolved.lan_interface in
      let host_ip = "%{prefix}.1" in
      let subnet = "%{prefix}.0/24" in
      let legacy_guest_ip = "%{prefix}.2" in
      let private_nets = "{ 10.0.0.0/8, 100.64.0.0/10, 172.16.0.0/12, 192.168.0.0/16 }" in

      let setup_net_nu = m%"
        #!%{p.nushell}/bin/nu
        let bridge = %{nu_quote cfg.bridge}
        let host_cidr = %{nu_quote "%{host_ip}/24"}
        let legacy_tap = %{nu_quote cfg.legacy_tap}
        let tap_user = %{nu_quote cfg.tap_user}

        let br_check = (^%{p.iproute2}/bin/ip link show $bridge | complete)
        if $br_check.exit_code != 0 {
          ^%{p.iproute2}/bin/ip link add name $bridge type bridge
        }
        ^%{p.iproute2}/bin/ip link set $bridge up

        let addr_out = (^%{p.iproute2}/bin/ip addr show $bridge | complete)
        if not ($addr_out.stdout | str contains $host_cidr) {
          ^%{p.iproute2}/bin/ip addr add $host_cidr dev $bridge
        }

        let tap_check = (^%{p.iproute2}/bin/ip link show $legacy_tap | complete)
        if $tap_check.exit_code != 0 {
          ^%{p.iproute2}/bin/ip tuntap add dev $legacy_tap mode tap user $tap_user
        }
        ^%{p.iproute2}/bin/ip link set $legacy_tap master $bridge
        ^%{p.iproute2}/bin/ip link set $legacy_tap up
      "% in

      let teardown_net_nu = m%"
        #!%{p.nushell}/bin/nu
        let bridge = %{nu_quote cfg.bridge}
        let legacy_tap = %{nu_quote cfg.legacy_tap}
        if (^%{p.iproute2}/bin/ip link show $legacy_tap | complete).exit_code == 0 {
          ^%{p.iproute2}/bin/ip link delete $legacy_tap
        }
        if (^%{p.iproute2}/bin/ip link show $bridge | complete).exit_code == 0 {
          ^%{p.iproute2}/bin/ip link delete $bridge
        }
      "% in

      let dhcp_host_lines =
        (["%{cfg.legacy_guest_mac},%{legacy_guest_ip}"] @ cfg.extra_dhcp_hosts)
        |> std.array.map (fun h => "dhcp-host=%{h}")
        |> std.string.join "\n"
      in
      let dnsmasq_conf =
        m%"
          interface=%{cfg.bridge}
          bind-dynamic
          port=0
          pid-file=
          dhcp-range=%{prefix}.2,%{prefix}.254,12h
          dhcp-option=option:router,%{host_ip}
          dhcp-leasefile=/var/lib/dnsmasq/dnsmasq.leases
        "%
        ++ dhcp_host_lines
        ++ "\n"
      in

      let extra_fwd_block =
        if std.array.length cfg.extra_forward_rules == 0 then
          ""
        else
          "\n    " ++ (std.string.join "\n    " cfg.extra_forward_rules)
      in
      let forward_table = m%"
        chain forward {
          type filter hook forward priority filter; policy accept;
          iifname != "%{cfg.bridge}" oifname != "%{cfg.bridge}" accept
          ct state vmap { established : accept, related : accept, invalid : drop }
          jump guest-allow
          counter drop comment "cloud-hypervisor: unlisted guest traffic"
        }

        chain guest-allow {
          iifname "%{cfg.bridge}" oifname "%{lan_iface}" ip saddr %{subnet} ip daddr != %{private_nets} udp dport 123 accept comment "cloud-hypervisor: guest NTP egress"%{extra_fwd_block}
        }
      "% in
      let nat_table = m%"
        chain postrouting {
          type nat hook postrouting priority srcnat; policy accept;
          oifname "%{lan_iface}" ip saddr %{subnet} ip daddr != %{private_nets} udp dport 123 masquerade
        }
      "% in

      let bridge_fw_iface =
        std.record.from_array [
          { field = cfg.bridge, value = { allowed_udp_ports = [67] } },
        ]
      in

      {
        output.host = {
          packages = [
            p."cloud-hypervisor",
            p.dnsmasq,
            p.iproute2,
            p.nushell,
          ],
          kernel = {
            modules = [cfg.kvm_module, "tun"],
          },
          sysctl = {
            "net.ipv4.ip_forward" = "1",
            "net.ipv4.conf.all.forwarding" = "1",
          },
          firewall = {
            enable = true,
            interfaces = bridge_fw_iface,
            extra_tables = {
              "inet cloud-hypervisor-forward" = forward_table,
              "ip cloud-hypervisor-nat" = nat_table,
            },
          },
          files = {
            "cloud-hypervisor/dnsmasq.conf".text = dnsmasq_conf,
            "cloud-hypervisor/bin/network-setup.nu" = { text = setup_net_nu, mode = "0755" },
            "cloud-hypervisor/bin/network-teardown.nu" = { text = teardown_net_nu, mode = "0755" },
          },
          units = {
            "cloud-hypervisor-network.service" = {
              sections = {
                Unit = {
                  Description = "Cloud Hypervisor bridge (%{cfg.bridge}) and legacy TAP (%{cfg.legacy_tap}) setup",
                  After = "network.target",
                  Before = "network-online.target",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/cloud-hypervisor/bin/network-setup.nu",
                  ExecStop = "%{p.nushell}/bin/nu --no-config-file /etc/cloud-hypervisor/bin/network-teardown.nu",
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "dnsmasq.service" = {
              sections = {
                Unit = {
                  Description = "DHCP-only dnsmasq for Cloud Hypervisor guests on %{cfg.bridge}",
                  After = ["network.target", "cloud-hypervisor-network.service"],
                  Wants = "cloud-hypervisor-network.service",
                },
                Service = {
                  Type = "simple",
                  User = "nobody",
                  ExecStart = "%{p.dnsmasq}/bin/dnsmasq --keep-in-foreground --pid-file= --conf-file=/etc/cloud-hypervisor/dnsmasq.conf",
                  StateDirectory = "dnsmasq",
                  Restart = "on-failure",
                  RestartSec = "3s",
                  CapabilityBoundingSet = ["CAP_NET_BIND_SERVICE", "CAP_NET_ADMIN", "CAP_NET_RAW"],
                  AmbientCapabilities = ["CAP_NET_BIND_SERVICE", "CAP_NET_ADMIN", "CAP_NET_RAW"],
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = ["/var/lib/dnsmasq"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        "cloud-hypervisor" = "/nix/store/00000000000000000000000000000000-cloud-hypervisor",
        dnsmasq = "/nix/store/00000000000000000000000000000000-dnsmasq",
        iproute2 = "/nix/store/00000000000000000000000000000000-iproute2",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run_host = fun mname =>
        (
          impl (
            onix.testing.mock_args {
              service = "cloud-hypervisor-host",
              role_name = 'host,
              instance_name = "cloud-hypervisor-host",
              machine_name = mname,
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let desktop_out = run_host "britton-desktop" in
      let aspen3_out = run_host "aspen3" in
      let desktop = desktop_out.host | onix.host.HostOutput in
      let aspen3 = aspen3_out.host | onix.host.HostOutput in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials desktop_out,
        credentials.assert_zero_clan_vars desktop_out,
        credentials.assert_zero_clan_vars aspen3_out,

        # Kernel modules, sysctls, bridge/TAP, DHCP-only dnsmasq
        desktop.kernel.modules == ["kvm-amd", "tun"],
        desktop.sysctl."net.ipv4.ip_forward" == "1",
        std.string.contains "172.16.0.1/24" desktop.files."cloud-hypervisor/bin/network-setup.nu".text,
        std.string.contains "172.16.2.1/24" aspen3.files."cloud-hypervisor/bin/network-setup.nu".text,
        std.string.contains "port=0" desktop.files."cloud-hypervisor/dnsmasq.conf".text,
        std.string.contains "pid-file=" desktop.files."cloud-hypervisor/dnsmasq.conf".text,
        std.string.contains "--pid-file=" desktop.units."dnsmasq.service".sections.Service.ExecStart,
        std.string.contains "dhcp-range=172.16.0.2,172.16.0.254,12h" desktop.files."cloud-hypervisor/dnsmasq.conf".text,
        std.string.contains "dhcp-range=172.16.2.2,172.16.2.254,12h" aspen3.files."cloud-hypervisor/dnsmasq.conf".text,

        # Isolation nftables + DHCP-only bridge firewall
        desktop.firewall.interfaces."br-chv".allowed_udp_ports == [67],
        std.string.contains "oifname \"enp13s0\"" desktop.firewall.extra_tables."inet cloud-hypervisor-forward",
        std.string.contains "oifname \"eth0\"" aspen3.firewall.extra_tables."inet cloud-hypervisor-forward",
        std.string.contains "masquerade" desktop.firewall.extra_tables."ip cloud-hypervisor-nat",

        # Negative contract tests
        onix.testing.assert_error_contains
          (_validate_settings_impl plain_defaults "unknown-machine")
          "not found in hosts map",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { vm_prefix | force = "172.16.9", lan_interface | force = "tailscale0" }) "britton-desktop")
          "not tailscale0",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
