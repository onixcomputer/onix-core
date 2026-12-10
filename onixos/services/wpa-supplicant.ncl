# Reusable native OnixOS WPA Supplicant module (`supplicant-<iface>.service`)
# for backup or primary wireless links (e.g. britton-mac-pro's `wld0` with
# `/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf`).
#
# Rejects `/nix/store`, `/run/secrets`, and `..` config paths at evaluation
# time, verifies secret config permissions in a pure-Nushell preflight, binds
# cleanly to `sys-subsystem-net-devices-<iface>.device` with
# `ConditionPathExists=<config_path>`, and optionally emits a systemd-networkd
# wireless DHCP profile with configurable route metric (1025 by default so
# wired Ethernet at metric 1024 stays primary).
#
# Pure Nickel + Nushell only (zero `.sh`/`.py` or POSIX shell scripts).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_valid_iface = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 15
    && std.string.is_match "^[A-Za-z0-9._-]+$" v
    && v != "."
    && v != ".."
    && !(std.string.contains ".." v)
  in
  let is_valid_driver = fun raw =>
    let d = if std.is_enum raw then std.to_string raw else raw in
    (std.is_enum raw || std.is_string raw)
    && std.array.elem d ["nl80211", "wext"]
  in
  let is_safe_arg = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[A-Za-z0-9._:/=+-]+$" v
  in
  let _validate_settings_impl = fun cfg =>
    let path_check = credentials.validate_non_store_secret_path "wpa-supplicant config_path" cfg.config_path in
    if !(is_valid_iface cfg.interface) then
      'Error {
        message = "wpa-supplicant: interface must be a valid Linux netdev name (1-15 chars, [A-Za-z0-9._-]+, no '..')",
      }
    else if path_check != 'Ok then
      path_check
    else if !(is_valid_driver cfg.driver) then
      'Error {
        message = "wpa-supplicant: driver must be 'nl80211 or 'wext",
      }
    else if !(std.is_number cfg.route_metric) || cfg.route_metric <= 0 then
      'Error {
        message = "wpa-supplicant: route_metric must be a positive integer",
      }
    else if !(std.is_array cfg.extra_args) || !(std.array.all is_safe_arg cfg.extra_args) then
      'Error {
        message = "wpa-supplicant: extra_args entries must be non-empty shell-safe arguments",
      }
    else
      'Ok
  in
  let InterfaceName =
    std.contract.custom (fun label v =>
      if is_valid_iface v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected a valid Linux interface name (1-15 chars, [A-Za-z0-9._-]+)"
        |> std.contract.blame
    )
  in
  let Driver =
    std.contract.custom (fun label v =>
      if is_valid_driver v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected wpa_supplicant driver 'nl80211 or 'wext"
        |> std.contract.blame
    )
  in
  let SafeArg =
    std.contract.custom (fun label v =>
      if is_safe_arg v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected a non-empty shell-safe argument"
        |> std.contract.blame
    )
  in
  let render_preflight_script = fun p cfg =>
    m%"
      #!%{p.nushell}/bin/nu
      # Preflight check for wpa_supplicant configuration on %{cfg.interface}.
      # Verifies that the config path is a real non-store regular file and is
      # not world-readable before launching wpa_supplicant.

      let config_path = %{nu_quote cfg.config_path}

      if not ($config_path | path exists) {
        error make { msg: $"wpa-supplicant: missing config file ($config_path)" }
      }

      let resolved = (^%{p.coreutils}/bin/readlink -e $config_path | str trim)
      if ($resolved | str starts-with "/nix/store/") {
        error make { msg: $"wpa-supplicant: refusing config inside /nix/store: ($resolved)" }
      }
      if ($resolved | path type) != "file" {
        error make { msg: $"wpa-supplicant: expected regular file at ($resolved)" }
      }

      let size = (ls $resolved | first | get size)
      if $size == 0b {
        error make { msg: $"wpa-supplicant: config file ($resolved) is empty" }
      }

      let mode_octal = (^%{p.coreutils}/bin/stat -c '%a' $resolved | str trim)
      let other_digit = ($mode_octal | split chars | last | into int)
      if $other_digit != 0 {
        error make { msg: $"wpa-supplicant: refusing world-accessible config ($resolved) with mode ($mode_octal); expected 0600 or 0400" }
      }
    "%
  in
  let host_impl = fun args =>
    let cfg = args.settings in
    let _validated =
      _validate_settings_impl cfg
      |> match {
        'Ok => true,
        'Error e => std.fail_with e.message,
      }
    in
    let p = args.package_paths in
    let iface = cfg.interface in
    let driver_str = if std.is_enum cfg.driver then std.to_string cfg.driver else cfg.driver in
    let unit_name = "supplicant-%{iface}.service" in
    let device_unit = "sys-subsystem-net-devices-%{iface}.device" in
    let script_rel = "wpa-supplicant/preflight-%{iface}.nu" in
    let extra_str =
      if cfg.extra_args == [] then
        ""
      else
        " " ++ (std.string.join " " cfg.extra_args)
    in
    let preflight_script = render_preflight_script p cfg in
    let network_files =
      if cfg.networkd_dhcp then
        {
          "99-wireless-client-%{iface}-dhcp.network" = m%"
            [Match]
            Name=%{iface}

            [Network]
            DHCP=yes
            IPv6PrivacyExtensions=kernel
            MulticastDNS=true

            [DHCPv4]
            RouteMetric=%{std.to_string cfg.route_metric}

            [IPv6AcceptRA]
            RouteMetric=%{std.to_string cfg.route_metric}
          "%,
        }
      else
        {}
    in
    let emitted_udev_rules =
      if cfg.udev_tag_systemd then
        {
          "99-wpa-supplicant-%{iface}.rules" = m%"
            ACTION=="add", SUBSYSTEM=="net", KERNEL=="%{iface}", TAG+="systemd"
          "%,
        }
      else
        {}
    in
    let creds_mode =
      if std.record.has_field "credentials_mode" cfg then cfg.credentials_mode else 'artifact
    in
    let creds_socket =
      if std.record.has_field "credentials_socket" cfg then cfg.credentials_socket else credentials.default_socket_path
    in
    let is_socket_mode = creds_mode == 'socket in
    let unit_ordering =
      credentials.socket_unit_ordering creds_mode device_unit "network.target"
    in
    let unit_condition =
      if is_socket_mode then
        {}
      else
        { ConditionPathExists = cfg.config_path }
    in
    let effective_config_arg =
      if is_socket_mode then
        "%d/wpa-supplicant-conf"
      else
        cfg.config_path
    in
    let svc_secret_opts =
      if is_socket_mode then
        {
          LoadCredential = [
            (credentials.bind_credential creds_mode creds_socket "wpa-supplicant-conf" cfg.config_path).directive,
          ],
        }
      else
        {
          ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/%{script_rel}",
          ReadOnlyPaths = [cfg.config_path],
        }
    in
    {
      output =
        {
          host = {
            packages = [p.wpa_supplicant, p.nushell],
            files."%{script_rel}" = {
              text = preflight_script,
              mode = "0755",
            },
            network = network_files,
            udev_rules = emitted_udev_rules,
            units."%{unit_name}" = {
              sections = {
                Unit =
                  {
                    Description = "WPA Supplicant (%{iface})",
                    BindsTo = device_unit,
                    Before = "network.target",
                  }
                  & unit_ordering
                  & unit_condition,
                Service =
                  {
                    Type = "simple",
                    ExecStart = "%{p.wpa_supplicant}/bin/wpa_supplicant -s -D%{driver_str} -i%{iface} -c%{effective_config_arg}%{extra_str}",
                    Restart = "on-failure",
                    RestartSec = "5s",
                    RuntimeDirectory = "wpa_supplicant-%{iface}",
                    RuntimeDirectoryMode = "0750",
                    CapabilityBoundingSet = ["CAP_NET_ADMIN", "CAP_NET_RAW"],
                    AmbientCapabilities = ["CAP_NET_ADMIN", "CAP_NET_RAW"],
                    NoNewPrivileges = "true",
                    PrivateTmp = "true",
                    ProtectSystem = "strict",
                    ProtectHome = "true",
                    ProtectClock = "true",
                    ProtectHostname = "true",
                    ProtectKernelLogs = "true",
                    ProtectKernelModules = "true",
                    ProtectKernelTunables = "true",
                    ProtectControlGroups = "true",
                    LockPersonality = "true",
                    MemoryDenyWriteExecute = "true",
                    RestrictNamespaces = "true",
                    RestrictRealtime = "true",
                    RestrictSUIDSGID = "true",
                    RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_NETLINK", "AF_PACKET", "AF_UNIX"],
                    SystemCallArchitectures = "native",
                    UMask = "0077",
                  }
                  & svc_secret_opts,
              },
              wanted_by = ["multi-user.target", device_unit],
            },
          },
        }
        & credentials.output_artifacts_for_mode creds_mode onix [{ path = cfg.config_path, secret = true }],
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/wpa-supplicant",
        description = "Reusable native OnixOS hardened wpa_supplicant service for wireless interfaces.",
        categories = ["networking", "wifi"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native OnixOS systemd-host replacement for NixOS networking.supplicant.<iface>.",
          },
        ],
      },
      packages = [
        "coreutils",
        "nushell",
        "wpa_supplicant",
      ],
      roles.host = {
        interface
          | doc "Wireless network interface name (e.g. wld0, wlan0)."
          | InterfaceName
          | default
          = "wld0",
        config_path
          | doc "Runtime path to wpa_supplicant.conf (rejects /nix/store, /run/secrets, and '..')."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/wpa_supplicant/wpa_supplicant.conf",
        driver
          | doc "wpa_supplicant driver backend ('nl80211 or 'wext)."
          | Driver
          | default
          = 'nl80211,
        networkd_dhcp
          | doc "Emit a systemd-networkd DHCP client profile for this wireless interface with route_metric."
          | Bool
          | default
          = true,
        route_metric
          | doc "DHCPv4 and IPv6 RA route metric for the wireless link (1025 keeps wired Ethernet primary at 1024)."
          | onix.PositiveInteger
          | default
          = 1025,
        extra_args
          | doc "Additional safe CLI arguments passed to wpa_supplicant."
          | Array SafeArg
          | default
          = [],
        udev_tag_systemd
          | doc "Emit a udev rule tagging the netdev with TAG+=\"systemd\" so sys-subsystem-net-devices-<iface>.device activates reliably."
          | Bool
          | default
          = true,
        credentials_mode
          | doc "Credential delivery mode: 'artifact (Clan /run/artifacts/...) or 'socket (live onix-creds-agent AF_UNIX socket with zero Clan vars)."
          | credentials.CredentialsMode
          | default
          = 'artifact,
        credentials_socket
          | doc "AF_UNIX socket path for systemd LoadCredential= when credentials_mode == 'socket."
          | credentials.NonStoreSecretPath
          | default
          = "/run/onix-creds/socket",
      },
    },

    impl = host_impl,

    tests | not_exported =
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        wpa_supplicant = "/nix/store/00000000000000000000000000000000-wpa_supplicant",
      }
      in
      let mac_pro_cfg = {
        interface = "wld0",
        config_path = "/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf",
        driver = 'nl80211,
        networkd_dhcp = true,
        route_metric = 1025,
        extra_args = [],
        udev_tag_systemd = true,
      }
      in
      let run = fun overrides =>
        (
          host_impl (
            onix.testing.mock_args {
              service = "wpa-supplicant",
              role_name = 'host,
              instance_name = "wpa-supplicant-wld0",
              machine_name = "britton-mac-pro",
              settings = mac_pro_cfg & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out = run {} in
      let host = out.host in
      let unit = host.units."supplicant-wld0.service" in
      let svc = unit.sections.Service in
      let pre_nu = host.files."wpa-supplicant/preflight-wld0.nu".text in
      let artifact_out = run { config_path | force = "/run/artifacts/backup-wifi/wpa_supplicant.conf" } in
      let all_file_keys = std.record.fields host.files in
      [
        # Positive: credential audit & pure Nushell (zero .sh/.py or POSIX shell)
        credentials.assert_no_dangling_credentials out,
        credentials.assert_no_dangling_credentials artifact_out,
        artifact_out.artifacts."backup-wifi".files."wpa_supplicant.conf".secret == true,
        !(all_file_keys |> std.array.any (fun k => std.string.is_match "\\.(sh|py)$" k)),
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" pre_nu,
        !(std.string.contains "/bin/sh" pre_nu),
        !(std.string.contains "/bin/bash" pre_nu),

        # Positive: supplicant-wld0.service binding, condition, command, and hardening
        unit.wanted_by == ["multi-user.target", "sys-subsystem-net-devices-wld0.device"],
        unit.sections.Unit.BindsTo == "sys-subsystem-net-devices-wld0.device",
        unit.sections.Unit.After == "sys-subsystem-net-devices-wld0.device",
        unit.sections.Unit.ConditionPathExists == "/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf",
        svc.ExecStart == "/nix/store/00000000000000000000000000000000-wpa_supplicant/bin/wpa_supplicant -s -Dnl80211 -iwld0 -c/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf",
        svc.ExecStartPre == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/wpa-supplicant/preflight-wld0.nu",
        svc.ProtectSystem == "strict",
        svc.NoNewPrivileges == "true",
        svc.MemoryDenyWriteExecute == "true",
        svc.CapabilityBoundingSet == ["CAP_NET_ADMIN", "CAP_NET_RAW"],
        svc.ReadOnlyPaths == ["/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf"],

        # Positive: networkd backup Wi-Fi metric (1025 > wired 1024) & udev rule
        std.string.contains "RouteMetric=1025" host.network."99-wireless-client-wld0-dhcp.network",
        std.string.contains "KERNEL==\"wld0\"" host.udev_rules."99-wpa-supplicant-wld0.rules",

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl mac_pro_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (mac_pro_cfg & { config_path | force = "/nix/store/abc-wifi/wpa_supplicant.conf" }))
          "/nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (mac_pro_cfg & { config_path | force = "/var/lib/../etc/shadow" }))
          "path traversal '..'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (mac_pro_cfg & { config_path | force = "/run/secrets/wifi/wpa.conf" }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (mac_pro_cfg & { interface | force = "bad/iface" }))
          "valid Linux netdev name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (mac_pro_cfg & { interface | force = "waytoolonginterfacename" }))
          "valid Linux netdev name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (mac_pro_cfg & { driver | force = "invalid" }))
          "'nl80211 or 'wext",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
