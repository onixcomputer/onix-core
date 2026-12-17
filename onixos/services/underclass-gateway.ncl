# Native Zero-Nix OnixOS `systemd-host` Underclass Enrolled Codex Pool +
# Loopback Mesh-LLM Gateway.
#
# Parity target:
#   - modules/llm-agents/underclass.nix
#   - inputs.underclass/nixos/module.nix
#   - machines/britton-desktop/configuration.nix (`underclass` control-plane
#     `MemoryLow = "1G"`, `CPUWeight = 200`)
#   - inventory/services/services.ncl (`underclass_mesh_gateway_port = 18081`)
#
# Zero-Nix / zero-Clan-vars invariants:
#   - Default `credentials_mode = 'socket` loads `underclass-env` and
#     `proxy-key` via systemd `LoadCredential=<id>:/run/onix-creds/socket`
#     (Aspen Vault / `onix-creds-agent.socket`) with ZERO Clan `vars/` artifacts.
#   - Pure Nickel + Nushell (zero Bash/POSIX shell wrappers).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_state_dir_name = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9_.-]+$" v && v != "." && v != ".."
  in
  let is_bind_address = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9._:\\[\\]-]+:[0-9]+$" v
  in
  let parse_bind_port = fun addr =>
    let parts = std.string.split ":" addr in
    let port_str = std.array.last parts in
    std.string.to_number port_str
  in
  let is_loopback_bind = fun addr =>
    std.string.is_match "^(127\\.0\\.0\\.1|\\[::1\\]|localhost):[0-9]+$" addr
  in
  let StateDirName = std.contract.from_predicate is_state_dir_name in
  let BindAddress = std.contract.from_predicate is_bind_address in

  let _validate_settings_impl = fun cfg =>
    if !(is_bind_address cfg.bind_address) then
      'Error { message = "underclass-gateway: bind_address must be of the form host:port" }
    else if (parse_bind_port cfg.bind_address) < 1 || (parse_bind_port cfg.bind_address) > 65535 then
      'Error { message = "underclass-gateway: bind_address port must be in 1..=65535" }
    else if !(cfg.open_firewall) && !(is_loopback_bind cfg.bind_address) then
      'Error { message = "underclass-gateway: non-loopback bind_address requires open_firewall = true" }
    else if !(is_state_dir_name cfg.state_directory) then
      'Error { message = "underclass-gateway: state_directory must match ^[A-Za-z0-9_.-]+$" }
    else if cfg.mesh_gateway_enable && (cfg.mesh_port < 1 || cfg.mesh_port > 65535) then
      'Error { message = "underclass-gateway: mesh_port must be in 1..=65535" }
    else if cfg.mesh_gateway_enable && cfg.mesh_port == (parse_bind_port cfg.bind_address) then
      'Error { message = "underclass-gateway: mesh_port must not collide with underclass bind_address port" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/underclass-gateway",
        description = "Zero-Nix native OnixOS Underclass enrolled Codex/Copilot subscription pool proxy and loopback Mesh-LLM chat-completions gateway.",
        categories = ["ai", "llm", "proxy"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host underclass.service and underclass-mesh-gateway.service units with LoadCredential wiring and control-plane MemoryLow/CPUWeight.",
          },
        ],
      },
      packages = [
        "coreutils",
        "nushell",
        "underclass",
        "underclass-mesh-gateway",
      ],
      roles.host =
        {
          bind_address
            | doc "Host:port on which underclass serves its local OpenAI/Responses proxy."
            | BindAddress
            | default
            = "127.0.0.1:8080",
          state_directory
            | doc "systemd StateDirectory name storing /var/lib/<name>/pool.db."
            | StateDirName
            | default
            = "underclass",
          open_firewall
            | doc "Open TCP bind_address port in host firewall (keep false for loopback-only pool)."
            | Bool
            | default
            = false,
          auto_codex_resets
            | doc "Whether underclass automatically spends banked Codex reset credits (keep false so resets stay operator-controlled)."
            | Bool
            | default
            = false,
          codex_cooldown_secs
            | doc "Optional Codex cooldown window in seconds (0 omits setting from config.toml)."
            | std.number.Nat
            | default
            = 0,
          copilot_cooldown_secs
            | doc "Optional Copilot cooldown window in seconds (0 omits setting from config.toml)."
            | std.number.Nat
            | default
            = 0,
          mesh_gateway_enable
            | doc "Run loopback underclass-mesh-gateway translating streamed Codex Responses into chat completions for Mesh-LLM."
            | Bool
            | default
            = true,
          mesh_port
            | doc "Loopback TCP port served by underclass-mesh-gateway for Mesh-LLM."
            | onix.Port
            | default
            = 18081,
          memory_low
            | doc "Control-plane cgroup MemoryLow reservation for underclass.service."
            | onix.NonEmptyString
            | default
            = "1G",
          cpu_weight
            | doc "Control-plane cgroup CPUWeight for underclass.service."
            | onix.PositiveInteger
            | default
            = 200,
          credentials_mode
            | doc "Credential delivery mode: 'socket (default, zero Clan vars via onix-creds-agent.socket) or 'artifact."
            | credentials.CredentialsMode
            | default
            = 'socket,
          credentials_socket
            | doc "AF_UNIX credential socket path when credentials_mode == 'socket."
            | credentials.SocketPath
            | default
            = "/run/onix-creds/socket",
          env_file_path
            | doc "Environment file holding UNDERCLASS_PROXY_KEY and UNDERCLASS_UI_TOKEN (used in 'artifact mode or local override)."
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/underclass/credentials/underclass.env",
          proxy_key_path
            | doc "Proxy API key file consumed by underclass-mesh-gateway (used in 'artifact mode or local override)."
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/underclass/credentials/proxy-key",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let is_socket_mode = cfg.credentials_mode == 'socket in
      let bind_port = parse_bind_port cfg.bind_address in

      let config_toml_lines =
        ["auto_codex_resets = %{if cfg.auto_codex_resets then "true" else "false"}"]
        @ (if cfg.codex_cooldown_secs > 0 then ["codex_cooldown_secs = %{std.to_string cfg.codex_cooldown_secs}"] else [])
        @ (if cfg.copilot_cooldown_secs > 0 then ["copilot_cooldown_secs = %{std.to_string cfg.copilot_cooldown_secs}"] else [])
      in
      let config_toml = (std.string.join "\n" config_toml_lines) ++ "\n" in

      let omp_provider_json =
        std.serialize 'Json {
          baseUrl = "http://%{cfg.bind_address}/v1",
          apiKey = "!%{p.coreutils}/bin/cat %{cfg.proxy_key_path}",
        }
      in

      let run_underclass_nu = m%"
        #!%{p.nushell}/bin/nu
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let env_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "underclass-env") | path exists) {
          $cred_dir | path join "underclass-env"
        } else {
          %{nu_quote cfg.env_file_path}
        }

        mut extra_env = {}
        if ($env_path | path exists) {
          for raw in (open --raw $env_path | lines) {
            let line = ($raw | str trim)
            if ($line | is-empty) or ($line | str starts-with "#") {
              continue
            }
            if ($line | str contains "=") {
              let parts = ($line | split row --number 2 "=")
              let k = ($parts | get 0 | str trim)
              let v = ($parts | get 1 | str trim | str trim --char '"' | str trim --char "'")
              if ($k | is-not-empty) {
                $extra_env = ($extra_env | upsert $k $v)
              }
            }
          }
        }

        with-env $extra_env {
          exec %{p.underclass}/bin/underclass serve --bind %{nu_quote cfg.bind_address}
        }
      "% in

      let underclass_env_binding =
        credentials.bind_env_credential cfg.credentials_mode cfg.credentials_socket "underclass-env" cfg.env_file_path
      in
      let underclass_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"]
      in
      let underclass_service_cred_fields =
        if is_socket_mode then
          {
            LoadCredential = [underclass_env_binding.directive],
            ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/underclass/bin/run-underclass.nu",
          }
        else
          {
            EnvironmentFile = [underclass_env_binding.directive],
            ExecStart = "%{p.underclass}/bin/underclass serve --bind %{cfg.bind_address}",
          }
      in

      let gateway_cred_directive =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "proxy-key" cfg.proxy_key_path).directive
      in
      let gateway_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["underclass.service"] ["underclass.service"]
      in
      let gateway_unit =
        if cfg.mesh_gateway_enable then
          {
            "underclass-mesh-gateway.service" = {
              sections = {
                Unit =
                  {
                    Description = "Loopback Underclass gateway for Mesh-LLM",
                    PartOf = "underclass.service",
                  }
                  & gateway_ordering,
                Service = {
                  ExecStart = "%{p."underclass-mesh-gateway"}/bin/underclass-mesh-gateway --listen 127.0.0.1:%{std.to_string cfg.mesh_port} --upstream http://%{cfg.bind_address}/v1 --key-file %d/proxy-key",
                  LoadCredential = [gateway_cred_directive],
                  DynamicUser = "true",
                  Restart = "on-failure",
                  RestartSec = "5s",
                  CapabilityBoundingSet = "",
                  IPAddressAllow = "localhost",
                  IPAddressDeny = "any",
                  LockPersonality = "true",
                  MemoryDenyWriteExecute = "true",
                  NoNewPrivileges = "true",
                  PrivateDevices = "true",
                  PrivateTmp = "true",
                  ProtectClock = "true",
                  ProtectControlGroups = "true",
                  ProtectHome = "true",
                  ProtectHostname = "true",
                  ProtectKernelLogs = "true",
                  ProtectKernelModules = "true",
                  ProtectKernelTunables = "true",
                  ProtectSystem = "strict",
                  RestrictAddressFamilies = ["AF_INET"],
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  SystemCallArchitectures = "native",
                  UMask = "0077",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let artifact_specs =
        [{ path = cfg.env_file_path, secret = true }]
        @ (if cfg.mesh_gateway_enable then [{ path = cfg.proxy_key_path, secret = true }] else [])
      in

      {
        output =
          {
            host = {
              packages = [
                p.underclass,
                p."underclass-mesh-gateway",
                p.nushell,
              ],
              firewall = {
                allowed_tcp_ports = if cfg.open_firewall then [bind_port] else [],
              },
              files = {
                "underclass/config.toml".text = config_toml,
                "underclass/omp-provider.json".text = omp_provider_json,
                "underclass/bin/run-underclass.nu" = { text = run_underclass_nu, mode = "0755" },
              },
              units =
                {
                  "underclass.service" = {
                    sections = {
                      Unit =
                        {
                          Description = "Underclass pooled Codex/Copilot subscription proxy",
                        }
                        & underclass_ordering,
                      Service =
                        {
                          Environment = [
                            "UNDERCLASS_DATA_DIR=/var/lib/%{cfg.state_directory}",
                            "UNDERCLASS_CONFIG_DIR=/etc/underclass",
                            "UNDERCLASS_MONITOR_SOCKET=/run/underclass/monitor.sock",
                          ],
                          DynamicUser = "true",
                          StateDirectory = cfg.state_directory,
                          RuntimeDirectory = "underclass",
                          RuntimeDirectoryMode = "0755",
                          MemoryLow = cfg.memory_low,
                          CPUWeight = cfg.cpu_weight,
                          Restart = "on-failure",
                          RestartSec = "5",
                          NoNewPrivileges = "true",
                          ProtectSystem = "strict",
                          ProtectHome = "true",
                          PrivateTmp = "true",
                          PrivateDevices = "true",
                          ProtectKernelTunables = "true",
                          ProtectKernelModules = "true",
                          ProtectControlGroups = "true",
                          RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                          RestrictNamespaces = "true",
                          LockPersonality = "true",
                          MemoryDenyWriteExecute = "true",
                          SystemCallArchitectures = "native",
                          UMask = "0077",
                        }
                        & underclass_service_cred_fields,
                    },
                    wanted_by = ["multi-user.target"],
                  },
                }
                & gateway_unit,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        underclass = "/nix/store/00000000000000000000000000000000-underclass",
        "underclass-mesh-gateway" = "/nix/store/00000000000000000000000000000000-underclass-mesh-gateway",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "underclass-gateway",
              role_name = 'host,
              instance_name = "underclass-gateway",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let uc_svc = sample.units."underclass.service".sections.Service in
      let gw_svc = sample.units."underclass-mesh-gateway.service".sections.Service in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults & strict zero-Nix / zero-Clan-vars invariants
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # Underclass pooled proxy + control-plane cgroup + config.toml
        uc_svc.DynamicUser == "true",
        uc_svc.MemoryLow == "1G",
        uc_svc.CPUWeight == 200,
        uc_svc.LoadCredential == ["underclass-env:/run/onix-creds/socket"],
        std.string.contains "auto_codex_resets = false" sample.files."underclass/config.toml".text,
        std.string.contains "http://127.0.0.1:8080/v1" sample.files."underclass/omp-provider.json".text,
        sample.firewall.allowed_tcp_ports == [],

        # Loopback mesh gateway
        gw_svc.DynamicUser == "true",
        gw_svc.IPAddressAllow == "localhost",
        gw_svc.IPAddressDeny == "any",
        gw_svc.LoadCredential == ["proxy-key:/run/onix-creds/socket"],
        std.string.contains "--listen 127.0.0.1:18081 --upstream http://127.0.0.1:8080/v1 --key-file %d/proxy-key" gw_svc.ExecStart,
        sample.units."underclass-mesh-gateway.service".sections.Unit.PartOf == "underclass.service",
        std.array.elem "onix-creds-agent.socket" sample.units."underclass-mesh-gateway.service".sections.Unit.After,

        # Negative contract validation
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { bind_address | force = "0.0.0.0:8080" }))
          "non-loopback bind_address requires open_firewall",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mesh_port | force = 8080 }))
          "must not collide with underclass bind_address port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_directory | force = "../escape" }))
          "state_directory must match",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
