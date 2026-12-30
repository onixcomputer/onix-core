# Native OnixOS roaming-laptop direct-LAN bind fallback (`output.host.dropins`).
#
# Mobile OnixOS hosts (e.g. laptops such as `aspen3`) declare a static home-LAN
# IPv4 address (`192.168.1.132`) for the 5-host direct-LAN Iroh mesh. When the
# laptop roams onto a different Wi-Fi subnet (e.g. `192.168.0.0/24`) or goes
# offline, services pinned to `--iroh-listen 192.168.1.132:...`, `--iroh-bind`,
# `--bind-addr`, or `--cluster-listen` fail with EADDRNOTAVAIL, taking down
# local loopback Vault (:8443), credential delivery (`onix-creds-agent`),
# loopback Mantle CAS (:7780), GC-immune rescue (:9429), and local Kiln MCP
# (:8095).
#
# This module layers first-class systemd drop-ins onto those four units without
# relaxing any static-server contract on desktop/server hosts:
#   - On home LAN (`lan_ipv4` assigned locally): binds `lan_ipv4` verbatim.
#   - While roaming: resolves the first active non-loopback, non-tailscale,
#     non-bridge/container RFC1918 IPv4 address (falling back to `127.0.0.1`
#     when offline) and preserves all loopback HTTP listeners, systemd
#     sandboxing, and `onixos-rescue-iroh.service` GC immunity (zero `/nix/store`
#     path in `onixos-rescue-iroh.service` `ExecStart`).
fun onix =>
  let fleet = import "../lib/fleet-contracts.ncl" in
  let roaming = import "../lib/roaming-bind.ncl" in
  let nu_quote = fleet.nu_quote in
  let shell_arg = fleet.shell_arg in
  ({
    interface = {
      manifest = {
        name = "onix-core/roaming-lan-bind",
        description = "First-class systemd drop-ins enabling roaming-safe direct-LAN bind fallback (active RFC1918 -> 127.0.0.1) for aspen-vault, mantle-cas-http, onixos-rescue-iroh, and kiln-fleet on mobile OnixOS laptops.",
        categories = ["onixos", "networking", "laptop", "reliability"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits systemd unit drop-ins and pure-Nushell bind-resolution helpers for OnixOS systemd-host laptops.",
          },
        ],
      },
      packages = [
        "coreutils",
        "iproute2",
        "nushell",
      ],
      roles.host = {
        lan_ipv4
          | doc "Configured static home-LAN RFC1918 IPv4 address preferred when assigned locally."
          | fleet.DirectLanIpv4,
        aspen_vault_listen_addr
          | doc "Loopback HTTP listen address for aspen-vault.service."
          | onix.NonEmptyString
          | default
          = "127.0.0.1:8443",
        aspen_vault_iroh_port
          | doc "Iroh QUIC UDP port for aspen-vault.service."
          | onix.Port
          | default
          = 8444,
        mantle_cas_port
          | doc "Loopback HTTP port for mantle-cas-http.service."
          | onix.Port
          | default
          = 7780,
        mantle_cas_iroh_port
          | doc "Iroh QUIC UDP port for mantle-cas-http.service."
          | onix.Port
          | default
          = 7781,
        rescue_udp_port
          | doc "Iroh QUIC UDP port for onixos-rescue-iroh.service."
          | onix.Port
          | default
          = 9429,
        kiln_preferred_leader
          | doc "Preferred Raft leader voter ID matching kiln-fleet-cluster."
          | onix.NonEmptyString
          | default
          = "britton-desktop",
        kiln_tick_ms
          | doc "Molten Raft tick interval in milliseconds matching kiln-fleet-cluster."
          | onix.PositiveInteger
          | default
          = 150,
        kiln_wait_secs
          | doc "Maximum seconds to wait for static lan_ipv4 before falling back while roaming."
          | onix.PositiveInteger
          | default
          = 5,
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let host_name = args.machine_name in
      let cluster_nodes = fleet.default_cluster_nodes in
      let self_node =
        if std.record.has_field host_name cluster_nodes then
          std.record.get host_name cluster_nodes
        else
          {
            lan_ipv4 = cfg.lan_ipv4,
            endpoint_id = "0000000000000000000000000000000000000000000000000000000000000000",
            raft_port = 9420,
            iroh_rpc_port = 9421,
            api_port = 8095,
          }
      in
      let sorted_peer_ids =
        std.record.fields cluster_nodes
        |> std.array.filter (fun m => m != host_name)
        |> std.array.sort std.string.compare
      in
      let peer_flags =
        sorted_peer_ids
        |> std.array.flat_map (fun peer_id =>
          let peer = std.record.get peer_id cluster_nodes in
          [
            "--cluster-peer",
            shell_arg "%{peer_id}=%{peer.lan_ipv4}:%{std.to_string peer.raft_port}",
          ]
        )
      in
      let peer_api_flags =
        sorted_peer_ids
        |> std.array.flat_map (fun peer_id =>
          let peer = std.record.get peer_id cluster_nodes in
          [
            "--cluster-peer-api",
            shell_arg "%{peer_id}=iroh://%{peer.endpoint_id}@%{peer.lan_ipv4}:%{std.to_string peer.iroh_rpc_port}",
          ]
        )
      in
      let launch_script =
        "#!%{p.nushell}/bin/nu\n"
        ++ roaming.resolve_ipv4_fn p.iproute2
        ++ "\n"
        ++ m%"
          def --wrapped main [...raw: string] {
            mut transport_json_out = ""
            mut rest = $raw
            if (($rest | length) >= 2) and (($rest | get 0) == "--write-transport-json") {
              $transport_json_out = ($rest | get 1)
              $rest = ($rest | skip 2)
            }
            if ($rest | length) < 3 {
              error make { msg: "roaming-bind-launch: expected [--write-transport-json <path>] <flag_name> <config_override> <bin> [args...]" }
            }
            let flag_name = ($rest | get 0)
            let config_override = ($rest | get 1)
            let bin = ($rest | get 2)
            let args = ($rest | skip 3)

            mut out: list<string> = []
            mut resolved_listen = ""
            mut i = 0
            let n = ($args | length)
            while $i < $n {
              let arg = ($args | get $i)
              if ($arg == $flag_name) and (($i + 1) < $n) {
                let spec = ($args | get ($i + 1))
                let parts = ($spec | split row ":")
                if ($parts | length) == 2 {
                  let resolved = (resolve_roaming_ipv4 ($parts | get 0))
                  let port = ($parts | get 1)
                  let listen_val = $"($resolved):($port)"
                  $resolved_listen = $listen_val
                  $out = ($out | append $arg | append $listen_val)
                } else {
                  $out = ($out | append $arg | append $spec)
                }
                $i = $i + 2
              } else if ($config_override != "-") and ($arg == "--config") and (($i + 1) < $n) {
                $out = ($out | append $arg | append $config_override)
                $i = $i + 2
              } else {
                $out = ($out | append $arg)
                $i = $i + 1
              }
            }

            if ($transport_json_out | is-not-empty) and ($resolved_listen | is-not-empty) {
              let src_transport = "/etc/aspen-vault/iroh-transport.json"
              if ($src_transport | path exists) {
                let doc = (open $src_transport | upsert iroh_listen $resolved_listen)
                let out_dir = ($transport_json_out | path dirname)
                mkdir $out_dir
                let tmp_file = $"($transport_json_out).tmp.($nu.pid)"
                ($doc | to json --indent 2) + "\n" | save --force $tmp_file
                let chmod_res = (^%{p.coreutils}/bin/chmod 0644 -- $tmp_file | complete)
                if $chmod_res.exit_code != 0 {
                  try { rm -f $tmp_file }
                  print -e $"warning: chmod 0644 failed on ($tmp_file): ($chmod_res.stderr | str trim)"
                } else {
                  ^%{p.coreutils}/bin/mv -Tf -- $tmp_file $transport_json_out
                }
              }
            }

            exec $bin ...$out
          }
        "%
      in
      let rescue_env_script =
        "#!%{p.nushell}/bin/nu\n"
        ++ roaming.resolve_ipv4_fn p.iproute2
        ++ "\n"
        ++ m%"
          let preferred = %{nu_quote cfg.lan_ipv4}
          let chosen = (resolve_roaming_ipv4 $preferred)
          let env_file = "/var/lib/onixos-rescue/state/bind.env"
          let tmp_file = $"($env_file).tmp.($nu.pid)"
          $"ONIXOS_RESCUE_BIND_ADDR=($chosen)\n" | save --force $tmp_file
          ^%{p.coreutils}/bin/chmod 0640 -- $tmp_file | complete | ignore
          ^%{p.coreutils}/bin/mv -Tf -- $tmp_file $env_file
        "%
      in
      let kiln_prepare_script =
        "#!%{p.nushell}/bin/nu\n"
        ++ roaming.resolve_ipv4_fn p.iproute2
        ++ "\n"
        ++ m%"
          let state_dir = "/var/lib/kiln-fleet/raft-state"
          let src_config = "/etc/kiln/kiln-fleet-standby.json"
          let runtime_config = "/run/kiln-fleet/kiln-fleet-standby.json"
          let lan_ip = %{nu_quote cfg.lan_ipv4}
          let rpc_port = %{std.to_string self_node.iroh_rpc_port}

          mkdir $state_dir
          mkdir "/run/kiln-fleet"

          for _ in 1..%{std.to_string cfg.kiln_wait_secs} {
            let addrs = (^%{p.iproute2}/bin/ip -4 addr show | complete)
            if $addrs.exit_code == 0 and ($addrs.stdout | str contains $"($lan_ip)/") {
              break
            }
            sleep 1sec
          }

          let chosen = (resolve_roaming_ipv4 $lan_ip)
          let cfg_doc = (open $src_config | upsert iroh_bind_addr $"($chosen):($rpc_port)")
          ($cfg_doc | to json --indent 2) + "\n" | save --force $runtime_config
          ^/run/current-system/sw/bin/kiln-fleet check-config --config $runtime_config
        "%
      in
      let vault_exec =
        std.string.join
          " "
          [
            "%{p.nushell}/bin/nu",
            "--no-config-file",
            "/etc/onix/bin/roaming-bind-launch.nu",
            "--write-transport-json",
            "/run/aspen-vault/iroh-transport.json",
            "--iroh-listen",
            "-",
            "/run/current-system/sw/bin/aspen-vault",
            "serve",
            "--listen",
            shell_arg cfg.aspen_vault_listen_addr,
            "--kek-file",
            "%d/kek",
            "--state-dir",
            "/var/lib/aspen-vault",
            "--iroh-key-file",
            "%d/iroh-key",
            "--peer-map",
            "/etc/aspen-vault/peer-map.json",
            "--iroh-listen",
            shell_arg "%{cfg.lan_ipv4}:%{std.to_string cfg.aspen_vault_iroh_port}",
          ]
      in
      let mantle_exec =
        std.string.join
          " "
          [
            "%{p.nushell}/bin/nu",
            "--no-config-file",
            "/etc/onix/bin/roaming-bind-launch.nu",
            "--iroh-bind",
            "-",
            "/run/current-system/sw/bin/mantle",
            "rust-cache",
            "cas-serve",
            "--bind",
            "127.0.0.1:%{std.to_string cfg.mantle_cas_port}",
            "--store",
            "/var/lib/kiln-mantle/cas",
            "--iroh-bind",
            "%{cfg.lan_ipv4}:%{std.to_string cfg.mantle_cas_iroh_port}",
            "--iroh-secret-key",
            "/var/lib/kiln-mantle/cas/iroh-secret.key",
            "--peers",
            "/etc/kiln/mantle-cas-peers.json",
            "--host",
            host_name,
          ]
      in
      let kiln_exec =
        std.string.join
          " "
          (
            [
              "%{p.nushell}/bin/nu",
              "--no-config-file",
              "/etc/onix/bin/roaming-bind-launch.nu",
              "--cluster-listen",
              "/run/kiln-fleet/kiln-fleet-standby.json",
              "/run/current-system/sw/bin/kiln-fleet",
              "run",
              "--config",
              "/etc/kiln/kiln-fleet-standby.json",
              "--unified",
              "--cluster-node-id",
              shell_arg host_name,
              "--cluster-listen",
              shell_arg "%{cfg.lan_ipv4}:%{std.to_string self_node.raft_port}",
            ]
            @ peer_flags
            @ peer_api_flags
            @ [
              "--cluster-key-file",
              "%d/cluster-key",
              "--cluster-state-dir",
              "/var/lib/kiln-fleet/raft-state",
              "--cluster-tick-ms",
              std.to_string cfg.kiln_tick_ms,
              "--cluster-preferred-leader",
              shell_arg cfg.kiln_preferred_leader,
            ]
          )
      in
      {
        output.host = {
          files = {
            "onix/bin/roaming-bind-launch.nu" = {
              text = launch_script,
              mode = "0755",
            },
            "onix/bin/roaming-rescue-env.nu" = {
              text = rescue_env_script,
              mode = "0755",
            },
            "onix/bin/roaming-kiln-prepare.nu" = {
              text = kiln_prepare_script,
              mode = "0755",
            },
          },
          dropins = {
            "aspen-vault.service"."20-roaming-bind.conf" = m%"
              [Unit]
              Wants=user-password-brittonr.service
              Before=user-password-brittonr.service

              [Service]
              RuntimeDirectory=aspen-vault
              RuntimeDirectoryMode=0755
              ReadWritePaths=/run/aspen-vault
              ExecStart=
              ExecStart=%{vault_exec}
            "%,
            "user-password-brittonr.service"."20-roaming-bind.conf" = m%"
              [Unit]
              PartOf=aspen-vault.service
              Wants=aspen-vault.service
              After=aspen-vault.service
            "%,
            "mantle-cas-http.service"."20-roaming-bind.conf" = m%"
              [Service]
              RestrictAddressFamilies=AF_NETLINK
              ExecStart=
              ExecStart=%{mantle_exec}
            "%,
            "onixos-rescue-sync.service"."20-roaming-bind.conf" = m%"
              [Service]
              ExecStartPost=%{p.nushell}/bin/nu --no-config-file /etc/onix/bin/roaming-rescue-env.nu
            "%,
            "onixos-rescue-iroh.service"."20-roaming-bind.conf" = m%"
              [Service]
              Environment="ONIXOS_RESCUE_BIND_ADDR=%{cfg.lan_ipv4}"
              EnvironmentFile=-/var/lib/onixos-rescue/state/bind.env
              ExecStart=
              ExecStart=/var/lib/onixos-rescue/bin/onixos-rescue rescue-serve --alpn /onix/rescue/1 --udp-port %{std.to_string cfg.rescue_udp_port} --fleet-registry /var/lib/onixos-rescue/etc/iroh-fleet.json --allowlist /var/lib/onixos-rescue/etc/allowlist.json --key-file /var/lib/onixos-rescue/state/iroh-secret.key --transport-policy iroh_only --bind-addr ${ONIXOS_RESCUE_BIND_ADDR}
            "%,
            "kiln-fleet.service"."20-roaming-bind.conf" = m%"
              [Service]
              RuntimeDirectory=kiln-fleet
              RuntimeDirectoryMode=0700
              ExecStartPre=
              ExecStartPre=%{p.nushell}/bin/nu --no-config-file /etc/onix/bin/roaming-kiln-prepare.nu
              ExecStart=
              ExecStart=%{kiln_exec}
            "%,
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        iproute2 = "/nix/store/00000000000000000000000000000000-iproute2",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let out =
        (
          impl (
            onix.testing.mock_args {
              service = "roaming-lan-bind",
              role_name = 'host,
              instance_name = "roaming-lan-bind",
              machine_name = "aspen3",
              settings =
                defaults
                & {
                  lan_ipv4 = "192.168.1.132",
                },
              packages = mock_pkgs,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let launch_text = out.files."onix/bin/roaming-bind-launch.nu".text in
      let vault_dropin = out.dropins."aspen-vault.service"."20-roaming-bind.conf" in
      let mantle_dropin = out.dropins."mantle-cas-http.service"."20-roaming-bind.conf" in
      let rescue_sync_dropin = out.dropins."onixos-rescue-sync.service"."20-roaming-bind.conf" in
      let rescue_dropin = out.dropins."onixos-rescue-iroh.service"."20-roaming-bind.conf" in
      let kiln_dropin = out.dropins."kiln-fleet.service"."20-roaming-bind.conf" in
      [
        std.record.has_field "onix/bin/roaming-bind-launch.nu" out.files,
        std.record.has_field "onix/bin/roaming-rescue-env.nu" out.files,
        std.record.has_field "onix/bin/roaming-kiln-prepare.nu" out.files,
        std.string.contains "RuntimeDirectory=aspen-vault" vault_dropin,
        std.string.contains "RuntimeDirectoryMode=0755" vault_dropin,
        std.string.contains "ReadWritePaths=/run/aspen-vault" vault_dropin,
        std.string.contains "--write-transport-json /run/aspen-vault/iroh-transport.json" vault_dropin,
        std.string.contains "--iroh-listen - /run/current-system/sw/bin/aspen-vault serve" vault_dropin,
        std.string.contains "--iroh-listen 192.168.1.132:8444" vault_dropin,
        std.string.contains "upsert iroh_listen $resolved_listen" launch_text,
        std.string.contains "chmod 0644" launch_text,
        std.string.contains "mv -Tf" launch_text,
        !(std.string.contains "--write-transport-json" mantle_dropin),
        !(std.string.contains "--write-transport-json" kiln_dropin),
        std.string.contains "RestrictAddressFamilies=AF_NETLINK" mantle_dropin,
        std.string.contains "--iroh-bind 192.168.1.132:7781" mantle_dropin,
        std.string.contains "/etc/onix/bin/roaming-rescue-env.nu" rescue_sync_dropin,
        std.string.contains "EnvironmentFile=-/var/lib/onixos-rescue/state/bind.env" rescue_dropin,
        std.string.contains "ExecStart=/var/lib/onixos-rescue/bin/onixos-rescue rescue-serve" rescue_dropin,
        !(std.string.contains "/nix/store/" rescue_dropin),
        !(std.string.contains "/mantle/store/" rescue_dropin),
        std.string.contains "RuntimeDirectory=kiln-fleet" kiln_dropin,
        std.string.contains "/run/kiln-fleet/kiln-fleet-standby.json" kiln_dropin,
        std.string.contains "--cluster-listen 192.168.1.132:9420" kiln_dropin,
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
