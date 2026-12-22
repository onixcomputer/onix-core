# Native Zero-Nix OnixOS `systemd-host` Wireless (iwd) + Bluetooth (BlueZ) + mDNS module.
#
# Matches `machines/aspen3/configuration.nix` and `inventory/tags/laptop.nix`:
#   - `iwd.service` with `/etc/iwd/main.conf` (MediaTek roaming policy:
#     `RoamThreshold=-75`, `RoamThreshold5G=-80`, `RoamRetryInterval=20`,
#     systemd name resolving, IPv6 enabled)
#   - `bluetooth.service` with `/etc/bluetooth/main.conf` (BlueZ experimental
#     APIs + ISO socket UUID `6fbaf188-05e0-496a-9885-d6ddfdb4e03e` for BAP/LE-Audio,
#     `AutoEnable=true`)
#   - Compatible mDNS support (`mdns_mode = "resolved"` by default to emit
#     `/etc/systemd/resolved.conf.d/20-wireless-mdns.conf` + UDP 5353 without
#     conflicting with `host-common.ncl`'s `avahi-daemon.service`, or
#     `mdns_mode = "avahi"` to own `avahi-daemon.service` standalone)
#   - `iwd`, `bluez`, and `bluetui` on `/run/current-system/sw/bin`
#
# Zero Nix packages and zero POSIX shell scripts.
fun onix =>
  let valid_mdns_modes = ["resolved", "avahi", "none"] in
  let valid_name_resolvers = ["systemd", "resolvconf", "none"] in

  let is_roam_dbm = fun v =>
    std.is_number v && v % 1 == 0 && v >= -100 && v <= -40
  in
  let is_roam_interval = fun v =>
    std.is_number v && v % 1 == 0 && v >= 5 && v <= 600
  in
  let is_uuid = fun v =>
    std.is_string v
    && std.string.is_match "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$" v
  in
  let is_mdns_mode = fun v => std.is_string v && std.array.elem v valid_mdns_modes in
  let is_name_resolver = fun v => std.is_string v && std.array.elem v valid_name_resolvers in
  let bool_ini = fun b => if b then "true" else "false" in

  let RoamDbm = std.contract.from_predicate is_roam_dbm in
  let RoamInterval = std.contract.from_predicate is_roam_interval in
  let KernelExperimentalUuid = std.contract.from_predicate is_uuid in
  let MdnsMode = std.contract.from_predicate is_mdns_mode in
  let NameResolver = std.contract.from_predicate is_name_resolver in

  let _validate_settings_impl = fun cfg =>
    if !(is_roam_dbm cfg.roam_threshold) then
      'Error { message = "wireless-iwd-bluetooth: roam_threshold must be an integer in -100..-40 dBm" }
    else if !(is_roam_dbm cfg.roam_threshold_5g) then
      'Error { message = "wireless-iwd-bluetooth: roam_threshold_5g must be an integer in -100..-40 dBm" }
    else if !(is_roam_interval cfg.roam_retry_interval) then
      'Error { message = "wireless-iwd-bluetooth: roam_retry_interval must be an integer in 5..=600 seconds" }
    else if !(is_name_resolver cfg.name_resolving_service) then
      'Error { message = "wireless-iwd-bluetooth: name_resolving_service must be one of systemd, resolvconf, none" }
    else if !(std.is_array cfg.bluetooth_kernel_experimental) || !(std.array.all is_uuid cfg.bluetooth_kernel_experimental) then
      'Error { message = "wireless-iwd-bluetooth: bluetooth_kernel_experimental entries must be valid UUIDs" }
    else if !(is_mdns_mode cfg.mdns_mode) then
      'Error { message = "wireless-iwd-bluetooth: mdns_mode must be one of resolved, avahi, none" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/wireless-iwd-bluetooth",
        description = "Native zero-Nix OnixOS iwd wireless daemon, BlueZ Bluetooth stack (LE-Audio/ISO experimental), and mDNS configuration.",
        categories = ["networking", "wireless", "bluetooth", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS iwd.service, bluetooth.service, optional avahi-daemon.service / resolved mDNS drop-in, and /etc/{iwd,bluetooth}/main.conf.",
          },
        ],
      },
      packages = [
        "avahi",
        "bluetui",
        "bluez",
        "iwd",
      ],
      roles.host =
        {
          enable_network_configuration
            | doc "Allow iwd to configure IPv4/IPv6 DHCP directly (set true when not using NetworkManager)."
            | Bool
            | default
            = true,
          roam_threshold
            | doc "2.4 GHz RSSI roaming threshold in dBm (-100..-40)."
            | RoamDbm
            | default
            = -75,
          roam_threshold_5g
            | doc "5 GHz RSSI roaming threshold in dBm (-100..-40)."
            | RoamDbm
            | default
            = -80,
          roam_retry_interval
            | doc "Seconds between roaming scan retries (5..=600)."
            | RoamInterval
            | default
            = 20,
          enable_ipv6
            | doc "Enable IPv6 on iwd-managed wireless interfaces."
            | Bool
            | default
            = true,
          name_resolving_service
            | doc "DNS integration backend used by iwd (systemd | resolvconf | none)."
            | NameResolver
            | default
            = "systemd",
          bluetooth_power_on_boot
            | doc "Power on Bluetooth adapters automatically on boot ([Policy] AutoEnable)."
            | Bool
            | default
            = true,
          bluetooth_experimental
            | doc "Enable BlueZ experimental D-Bus features required for battery reporting and BAP."
            | Bool
            | default
            = true,
          bluetooth_kernel_experimental
            | doc "Kernel experimental UUIDs passed to BlueZ [General] KernelExperimental (default enables ISO sockets for LE-Audio/BAP)."
            | Array KernelExperimentalUuid
            | default
            = ["6fbaf188-05e0-496a-9885-d6ddfdb4e03e"],
          mdns_mode
            | doc "mDNS mode: 'resolved' (conflict-free systemd-resolved drop-in alongside host-common), 'avahi' (emit standalone avahi-daemon.service), or 'none'."
            | MdnsMode
            | default
            = "resolved",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let iwd_conf = m%"
        [General]
        EnableNetworkConfiguration=%{bool_ini cfg.enable_network_configuration}
        RoamThreshold=%{std.to_string cfg.roam_threshold}
        RoamThreshold5G=%{std.to_string cfg.roam_threshold_5g}
        RoamRetryInterval=%{std.to_string cfg.roam_retry_interval}

        [Network]
        EnableIPv6=%{bool_ini cfg.enable_ipv6}
        NameResolvingService=%{cfg.name_resolving_service}
      "%
      in
      let kernel_exp_line =
        if std.array.length cfg.bluetooth_kernel_experimental > 0 then
          "KernelExperimental=%{std.string.join "," cfg.bluetooth_kernel_experimental}\n"
        else
          ""
      in
      let bluetooth_conf =
        m%"
          [General]
          Experimental=%{bool_ini cfg.bluetooth_experimental}
          FastConnectable=true
        "%
        ++ kernel_exp_line
        ++ m%"

          [Policy]
          AutoEnable=%{bool_ini cfg.bluetooth_power_on_boot}
        "%
      in
      let is_avahi = cfg.mdns_mode == "avahi" in
      let is_resolved = cfg.mdns_mode == "resolved" in
      let mdns_files =
        if is_avahi then
          {
            "avahi/avahi-daemon.conf".text = m%"
              [publish]
              disable-publishing=yes
              disable-user-service-publishing=yes
              publish-addresses=no
              publish-domain=no
              publish-hinfo=no
              publish-workstation=no

              [reflector]
              enable-reflector=no

              [server]
              allow-point-to-point=no
              browse-domains=
              domain-name=local
              host-name=%{args.machine_name}
              use-ipv4=yes
              use-ipv6=yes
            "%,
          }
        else if is_resolved then
          {
            "systemd/resolved.conf.d/20-wireless-mdns.conf".text = m%"
              [Resolve]
              MulticastDNS=resolve
            "%,
          }
        else
          {}
      in
      let avahi_units =
        if is_avahi then
          {
            "avahi-daemon.socket" = {
              sections = {
                Unit = {
                  Description = "Avahi mDNS/DNS-SD Stack Activation Socket",
                  After = "systemd-tmpfiles-setup.service",
                },
                Socket.ListenStream = "/run/avahi-daemon/socket",
              },
              wanted_by = ["sockets.target"],
            },
            "avahi-daemon.service" = {
              sections = {
                Unit = {
                  Description = "Avahi mDNS/DNS-SD Stack",
                  Requires = "avahi-daemon.socket",
                },
                Service = {
                  Type = "dbus",
                  BusName = "org.freedesktop.Avahi",
                  ExecStart = "%{p.avahi}/sbin/avahi-daemon -f /etc/avahi/avahi-daemon.conf",
                  CapabilityBoundingSet = ["CAP_SYS_CHROOT", "CAP_SETUID", "CAP_SETGID"],
                  NoNewPrivileges = "true",
                  PrivateDevices = "true",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_NETLINK", "AF_UNIX"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      {
        output.host =
          {
            packages = [p.iwd, p.bluez, p.bluetui] @ (if is_avahi then [p.avahi] else []),
            dbus_packages = [p.iwd, p.bluez] @ (if is_avahi then [p.avahi] else []),
            udev_packages = [p.bluez],
            tmpfiles =
              [
                "d /var/lib/iwd 0700 root root -",
                "d /var/lib/bluetooth 0700 root root -",
              ]
              @ (if is_avahi then ["d /run/avahi-daemon 0755 avahi avahi -"] else []),
            files =
              {
                "iwd/main.conf".text = iwd_conf,
                "bluetooth/main.conf".text = bluetooth_conf,
              }
              & mdns_files,
            units =
              {
                "iwd.service" = {
                  sections = {
                    Unit = {
                      Description = "Wireless service (iwd)",
                      After = "network-pre.target",
                      Before = "network.target",
                      Wants = "network.target",
                    },
                    Service = {
                      Type = "dbus",
                      BusName = "net.connman.iwd",
                      ExecStart = "%{p.iwd}/libexec/iwd",
                      NotifyAccess = "main",
                      LimitNPROC = "1",
                      Restart = "on-failure",
                      CapabilityBoundingSet = ["CAP_NET_ADMIN", "CAP_NET_RAW", "CAP_NET_BIND_SERVICE"],
                      ProtectSystem = "full",
                      ProtectHome = "yes",
                      StateDirectory = "iwd",
                      StateDirectoryMode = "0700",
                      ConfigurationDirectory = "iwd",
                      ConfigurationDirectoryMode = "0755",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
                "bluetooth.service" = {
                  sections = {
                    Unit = {
                      Description = "Bluetooth service",
                      Documentation = "man:bluetoothd(8)",
                      ConditionPathIsDirectory = "/sys/class/bluetooth",
                    },
                    Service = {
                      Type = "dbus",
                      BusName = "org.bluez",
                      ExecStart = "%{p.bluez}/libexec/bluetooth/bluetoothd -f /etc/bluetooth/main.conf",
                      NotifyAccess = "main",
                      CapabilityBoundingSet = ["CAP_NET_ADMIN", "CAP_NET_BIND_SERVICE"],
                      LimitNPROC = "1",
                      ProtectHome = "true",
                      ProtectSystem = "full",
                      PrivateTmp = "true",
                      ProtectKernelTunables = "true",
                      ProtectControlGroups = "true",
                      StateDirectory = "bluetooth",
                      StateDirectoryMode = "0700",
                      ConfigurationDirectory = "bluetooth",
                      ConfigurationDirectoryMode = "0555",
                    },
                  },
                  wanted_by = ["bluetooth.target", "multi-user.target"],
                },
              }
              & avahi_units,
            dropins =
              if cfg.enable_network_configuration then
                {
                  "systemd-networkd-wait-online.service"."iwd-wifi-only.conf" = m%"
                    [Service]
                    SuccessExitStatus=1
                  "%,
                }
              else
                {},
            firewall = {
              allowed_udp_ports = if cfg.mdns_mode != "none" then [5353] else [],
            },
          }
          & (
            if is_avahi then
              {
                groups.avahi = {},
                users.avahi = {
                  group = "avahi",
                  description = "avahi-daemon privilege separation user",
                },
              }
            else
              {}
          ),
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        avahi = "/nix/store/00000000000000000000000000000000-avahi",
        bluetui = "/nix/store/00000000000000000000000000000000-bluetui",
        bluez = "/nix/store/00000000000000000000000000000000-bluez",
        iwd = "/nix/store/00000000000000000000000000000000-iwd",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "wireless-iwd-bluetooth",
              role_name = 'host,
              instance_name = "wireless-iwd-bluetooth",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let with_avahi = run { mdns_mode | force = "avahi" } in
      let no_mdns = run { mdns_mode | force = "none", bluetooth_kernel_experimental | force = [] } in
      let plain_cfg = {
        enable_network_configuration = true,
        roam_threshold = -75,
        roam_threshold_5g = -80,
        roam_retry_interval = 20,
        enable_ipv6 = true,
        name_resolving_service = "systemd",
        bluetooth_power_on_boot = true,
        bluetooth_experimental = true,
        bluetooth_kernel_experimental = ["6fbaf188-05e0-496a-9885-d6ddfdb4e03e"],
        mdns_mode = "resolved",
      }
      in
      let iwd_conf = sample.files."iwd/main.conf".text in
      let bt_conf = sample.files."bluetooth/main.conf".text in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      [
        # Positive: JSON-serializable defaults and zero Nix packages
        std.is_string (std.serialize 'Json plain_cfg),
        !(std.array.any has_nix_pkg interface.packages),
        std.array.elem mock_packages.iwd sample.packages,
        std.array.elem mock_packages.bluez sample.packages,
        std.array.elem mock_packages.iwd sample.dbus_packages,
        std.array.elem mock_packages.bluez sample.dbus_packages,
        sample.udev_packages == [mock_packages.bluez],

        # Positive: iwd.service + /etc/iwd/main.conf
        sample.units."iwd.service".sections.Service.BusName == "net.connman.iwd",
        sample.units."iwd.service".sections.Service.ExecStart == "%{mock_packages.iwd}/libexec/iwd",
        std.string.contains "RoamThreshold=-75" iwd_conf,
        std.string.contains "RoamThreshold5G=-80" iwd_conf,
        std.string.contains "RoamRetryInterval=20" iwd_conf,
        std.string.contains "NameResolvingService=systemd" iwd_conf,

        # Positive: bluetooth.service + /etc/bluetooth/main.conf
        sample.units."bluetooth.service".sections.Service.BusName == "org.bluez",
        sample.units."bluetooth.service".sections.Service.ExecStart == "%{mock_packages.bluez}/libexec/bluetooth/bluetoothd -f /etc/bluetooth/main.conf",
        std.string.contains "Experimental=true" bt_conf,
        std.string.contains "KernelExperimental=6fbaf188-05e0-496a-9885-d6ddfdb4e03e" bt_conf,
        std.string.contains "AutoEnable=true" bt_conf,
        !(std.string.contains "KernelExperimental=" no_mdns.files."bluetooth/main.conf".text),

        # Positive: mDNS modes (conflict-free resolved default + standalone avahi + none)
        !(std.record.has_field "avahi-daemon.service" sample.units),
        std.string.contains "MulticastDNS=resolve" sample.files."systemd/resolved.conf.d/20-wireless-mdns.conf".text,
        sample.firewall.allowed_udp_ports == [5353],
        std.record.has_field "avahi-daemon.service" with_avahi.units,
        std.string.contains "host-name=aspen3" with_avahi.files."avahi/avahi-daemon.conf".text,
        no_mdns.firewall.allowed_udp_ports == [],
        std.string.contains "SuccessExitStatus=1" sample.dropins."systemd-networkd-wait-online.service"."iwd-wifi-only.conf",
        !(std.record.has_field "systemd-networkd-wait-online.service" (run { enable_network_configuration | force = false }).dropins),

        # Negative: fail-closed contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { roam_threshold | force = -10 }))
          "roam_threshold",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { roam_threshold_5g | force = -120 }))
          "roam_threshold_5g",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { roam_retry_interval | force = 2 }))
          "roam_retry_interval",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { name_resolving_service | force = "dnsmasq" }))
          "name_resolving_service",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bluetooth_kernel_experimental | force = ["not-a-uuid"] }))
          "bluetooth_kernel_experimental",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mdns_mode | force = "bonjour" }))
          "mdns_mode",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
