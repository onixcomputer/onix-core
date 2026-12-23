# Personal Rex terminal server on OnixOS systemd-host with host Tailscale Serve
# (:7443 + optional Port Mesh :7444), declarative Onix Lua config (`/etc/rex/init.lua`),
# safe session auto-resurrection, and `onix-mesh` Aspen Dataspace continuity metadata.
#
# Uses pure Nushell (`.nu`) lifecycle helpers (zero `.sh` / `bash` / Python).
# NixOS uses `modules/rex/nixos.nix` + `modules/rex/onix-mesh.nix` with the
# matching runtime contract.
fun onix =>
  let fleet = import "../lib/fleet-contracts.ncl" in
  let init_lua_text = import "../../modules/rex/init.lua" as 'Text in
  let ContinuityMode = [| 'dataspace, 'legacy_ssh |] in
  let continuity_mode_str = fun mode =>
    mode
    |> match {
      'dataspace => "dataspace",
      'legacy_ssh => "legacy-ssh",
    }
  in
  let MeshPeer = {
    host | onix.NonEmptyString,
    lan_ipv4 | fleet.DirectLanIpv4,
    endpoint_id | fleet.LowerHex64,
    iroh_port | onix.Port | default = 9436,
    continuity_http_port | onix.Port | default = 18090,
  }
  in
  let default_mesh_peers = [
    {
      host = "britton-desktop",
      lan_ipv4 = "192.168.1.252",
      endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
      iroh_port = 9436,
      continuity_http_port = 18090,
    },
    {
      host = "aspen1",
      lan_ipv4 = "192.168.1.239",
      endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
      iroh_port = 9436,
      continuity_http_port = 18090,
    },
    {
      host = "aspen2",
      lan_ipv4 = "192.168.1.130",
      endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
      iroh_port = 9436,
      continuity_http_port = 18090,
    },
    {
      host = "aspen3",
      lan_ipv4 = "192.168.1.132",
      endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
      iroh_port = 9436,
      continuity_http_port = 18090,
    },
    {
      host = "britton-mac-pro",
      lan_ipv4 = "192.168.1.52",
      endpoint_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
      iroh_port = 9436,
      continuity_http_port = 18090,
    },
  ]
  in
  let is_fabric_port_id = fun v =>
    std.is_string v && std.string.is_match "^[a-z0-9][a-z0-9._-]{1,126}\\.v[0-9]+$" v
  in
  let FabricPortId = std.contract.from_predicate is_fabric_port_id in
  # Direct-LAN SSH peer endpoints for hosts opting out of Tailscale Serve
  # (upstream `rex` 1.0.1 does not support `iroh://` server endpoints).
  let direct_lan_peer_hosts_for = fun user => {
    aspen1 = "ssh://%{user}@192.168.1.239",
    aspen2 = "ssh://%{user}@192.168.1.130",
    aspen3 = "ssh://%{user}@192.168.1.132",
    britton-desktop = "ssh://%{user}@192.168.1.252",
    britton-mac-pro = "ssh://%{user}@192.168.1.52",
  }
  in
  let aspen_native_peer_hosts = direct_lan_peer_hosts_for "brittonr" in
  let legacy_tailscale_peer_hosts_for = fun port_str => {
    aspen1 = "https://aspen1.bison-tailor.ts.net:%{port_str}",
    aspen2 = "https://aspen2-1.bison-tailor.ts.net:%{port_str}",
    aspen3 = "https://aspen3-1.bison-tailor.ts.net:%{port_str}",
    britton-air = "https://brittonrs-macbook-air.bison-tailor.ts.net:%{port_str}",
    britton-desktop = "https://britton-desktop.bison-tailor.ts.net:%{port_str}",
    britton-mac-pro = "https://britton-mac-pro.bison-tailor.ts.net:%{port_str}",
    instantfill-vm = "https://instantfill-vm.bison-tailor.ts.net",
  }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/rex",
        description = "Personal Rex terminal server with host Tailscale Serve (:7443, optional Port Mesh :7444), declarative Onix Lua config (/etc/rex/init.lua), auto-resurrect, and onix-mesh Dataspace continuity metadata.",
        categories = ["terminal", "remote", "continuity", "onix-mesh"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS uses modules/rex/nixos.nix + modules/rex/onix-mesh.nix; this module emits the matching systemd-host user and system units plus /etc/aspen-fabric/onix-mesh.json.",
          },
        ],
      },
      packages = ["coreutils", "nushell", "rex"],
      roles.host = {
        user | String | default = "brittonr",
        legacy_tailscale_serve
          | doc "Expose personal Rex over host Tailscale Serve (--extra-listen tailnet-serve://..., rex-tailscale-serve.service, and *.bison-tailor.ts.net:7443 host seeds). Defaults to true because upstream rex 1.0.1 has no iroh:// server transport; set false for direct-LAN ssh:// seeds only."
          | Bool
          | default
          = true,
        tailscale_serve_port | Number | default = 7443,
        port_mesh_serve
          | doc "Also expose the local rex-niri Port Mesh HTTP server over host Tailscale Serve (:7444 -> 127.0.0.1:<port_mesh_local_port>)."
          | Bool
          | default
          = false,
        port_mesh_serve_port | onix.Port | default = 7444,
        port_mesh_local_port
          | doc "Local loopback port on which rex-niri-daemon serves Port Mesh (default 18080)."
          | onix.Port
          | default
          = 18080,
        port_mesh_base_url
          | doc "Explicit REX_NIRI_PORT_MESH_BASE_URL override (defaults to http://127.0.0.1:<port_mesh_local_port> when empty)."
          | String
          | default
          = "",
        continuity_mode
          | doc "Continuity transport mode ('dataspace default via onix-mesh, or 'legacy_ssh opt-in bridge)."
          | ContinuityMode
          | default
          = 'dataspace,
        dataspace_port
          | doc "Aspen Dataspace protocol port ID used for peer continuity replication."
          | FabricPortId
          | default
          = "onix.mesh.continuity.dataspace.v1",
        continuity_http_port
          | doc "Loopback HTTP/SSE continuity port served by onix-mesh (default 18090, conflict-free with Traefik :18080)."
          | onix.Port
          | default
          = 18090,
        iroh_port
          | doc "Direct RFC1918 LAN UDP port for onix-mesh Iroh QUIC continuity peer sync."
          | onix.Port
          | default
          = 9436,
        legacy_ssh_tunnels
          | doc "Opt-in compatibility toggle for legacy SSH tunnel polling (false by default under onix-mesh)."
          | Bool
          | default
          = false,
        mesh_peers
          | doc "Fleet peers participating in onix-mesh Aspen Dataspace continuity."
          | Array MeshPeer
          | default
          = default_mesh_peers,
        peer_hosts
          | doc "Rex fleet peer host seeds (defaults to *.bison-tailor.ts.net:7443 when legacy_tailscale_serve = true, or direct-LAN ssh:// endpoints when false)."
          | { _ : String }
          | default
          = aspen_native_peer_hosts,
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let port_str = std.to_string cfg.tailscale_serve_port in
      let port_mesh_port_str = std.to_string cfg.port_mesh_serve_port in
      let port_mesh_local_port_str = std.to_string cfg.port_mesh_local_port in
      let mode_str = continuity_mode_str cfg.continuity_mode in
      let legacy_ssh_flag =
        if cfg.legacy_ssh_tunnels || cfg.continuity_mode == 'legacy_ssh then "1" else "0"
      in
      let resolved_local_continuity_url = "http://127.0.0.1:%{std.to_string cfg.continuity_http_port}" in
      let resolved_port_mesh_base_url =
        if cfg.port_mesh_base_url != "" then
          cfg.port_mesh_base_url
        else
          "http://127.0.0.1:%{port_mesh_local_port_str}"
      in
      let remote_mesh_peers =
        cfg.mesh_peers
        |> std.array.filter (fun peer => peer.host != args.machine_name)
        |> std.array.map (fun peer =>
          let iroh_p = if std.record.has_field "iroh_port" peer then peer.iroh_port else cfg.iroh_port in
          {
            host = peer.host,
            lan_address = peer.lan_ipv4,
            iroh_port = iroh_p,
            dataspace_port = cfg.dataspace_port,
            iroh_endpoint_id = peer.endpoint_id,
            iroh_url = "iroh://%{peer.endpoint_id}@%{peer.lan_ipv4}:%{std.to_string iroh_p}",
          }
        )
      in
      let self_peer_matches =
        cfg.mesh_peers |> std.array.filter (fun peer => peer.host == args.machine_name)
      in
      let self_lan_ip =
        if std.array.length self_peer_matches > 0 then
          (std.array.first self_peer_matches).lan_ipv4
        else
          "127.0.0.1"
      in
      let self_endpoint_id =
        if std.array.length self_peer_matches > 0 then
          (std.array.first self_peer_matches).endpoint_id
        else
          null
      in
      let peer_urls_csv =
        remote_mesh_peers
        |> std.array.map (fun peer => peer.iroh_url)
        |> std.string.join ","
      in
      let onix_mesh_json =
        std.serialize 'Json {
          schema = "onix.mesh.continuity.v1",
          node_id = "node:%{args.machine_name}",
          host = args.machine_name,
          mode = mode_str,
          dataspace_port = cfg.dataspace_port,
          transport = "iroh-direct-lan",
          local_continuity_url = resolved_local_continuity_url,
          continuity_http_port = cfg.continuity_http_port,
          iroh_listen_address = "%{self_lan_ip}:%{std.to_string cfg.iroh_port}",
          iroh_port = cfg.iroh_port,
          iroh_endpoint_id = self_endpoint_id,
          iroh_fleet_registry = "/etc/kiln/iroh-fleet.json",
          legacy_ssh_tunnels = (legacy_ssh_flag == "1"),
          peers = remote_mesh_peers,
        }
        ++ "\n"
      in
      let effective_peer_hosts =
        let base_peers =
          if cfg.peer_hosts == aspen_native_peer_hosts then
            if cfg.legacy_tailscale_serve then
              legacy_tailscale_peer_hosts_for port_str
            else
              direct_lan_peer_hosts_for cfg.user
          else
            cfg.peer_hosts
        in
        base_peers
        |> std.record.to_array
        |> std.array.filter (fun kv => kv.field != args.machine_name)
        |> std.record.from_array
      in
      let peer_hosts_json = std.serialize 'Json effective_peer_hosts in
      let tailscale_bin =
        if std.record.has_field "tailscale" p then
          "%{p.tailscale}/bin/tailscale"
        else
          "/run/current-system/sw/bin/tailscale"
      in
      let port_mesh_serve_line =
        if cfg.port_mesh_serve then
          "\n      ^\"%{tailscale_bin}\" serve --bg --https=%{port_mesh_port_str} \"http://127.0.0.1:%{port_mesh_local_port_str}\""
        else
          ""
      in
      let serve_script =
        m%"
          #!%{p.nushell}/bin/nu
          let uid = (^"%{p.coreutils}/bin/id" -u %{fleet.nu_quote cfg.user} | str trim)
          for _ in 1..30 {
            let st = (do { ^"%{tailscale_bin}" status --peers=false --json } | complete)
            if $st.exit_code == 0 {
              let parsed = (try { $st.stdout | from json --strict } catch { {} })
              if (($parsed.BackendState? | default "") == "Running") {
                ^"%{tailscale_bin}" serve --bg --https=%{port_str} $"unix:/run/user/($uid)/rex/tailnet.sock"%{port_mesh_serve_line}
                exit 0
              }
            }
            sleep 1sec
          }
          print -e "rex-tailscale-serve: tailscale is not running after 30s"
          exit 1
        "%
      in
      let seed_script =
        m%"
          #!%{p.nushell}/bin/nu
          mut hosts_json = ""
          for _ in 1..10 {
            let res = (do { ^"%{p.rex}/bin/rex" --autostart=false --timeout 3s hosts list --json } | complete)
            if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
              $hosts_json = $res.stdout
              break
            }
            sleep 1sec
          }
          if ($hosts_json | is-empty) {
            print -e "rex-hosts-seed: rex hosts list did not succeed within 10s"
            exit 1
          }
          let parsed = (try { $hosts_json | from json --strict } catch { { hosts: [] } })
          let current_hosts = (
            ($parsed.hosts? | default [])
            | each {|entry| if ($entry.host? != null) { $entry.host } else { $entry } }
          )
          let desired = (%{fleet.nu_quote peer_hosts_json} | from json --strict)
          for row in ($desired | transpose label endpoint) {
            let target_label = ($row.label | str lowercase)
            let matching = ($current_hosts | where {|h| (($h.label? | default "" | str lowercase) == $target_label) })
            if ($matching | is-not-empty) {
              let existing_eps = ($matching | each {|h| ($h.endpoints? | default []) } | flatten)
              if not ($row.endpoint in $existing_eps) {
                mut args = [--endpoint $row.endpoint]
                for ep in $existing_eps {
                  if ($ep | is-not-empty) and ($ep != $row.endpoint) and (not ($ep | str starts-with "iroh://")) {
                    $args = ($args | append [--endpoint $ep])
                  }
                }
                ^"%{p.rex}/bin/rex" --autostart=false --timeout 5s hosts edit $row.label ...$args
              }
            } else {
              ^"%{p.rex}/bin/rex" --autostart=false --timeout 5s hosts add $row.label $row.endpoint
            }
          }
        "%
      in
      let auto_resurrect_script =
        m%"
          #!%{p.nushell}/bin/nu
          let rex_niri_hits = (which rex-niri)
          if ($rex_niri_hits | is-empty) {
            exit 0
          }
          let rex_niri_bin = ($rex_niri_hits | get 0.path)
          mut ls_out = ""
          mut ready = false
          for _ in 1..10 {
            let res = (do { ^"%{p.rex}/bin/rex" --autostart=false --timeout 2s ls } | complete)
            if $res.exit_code == 0 {
              $ls_out = $res.stdout
              $ready = true
              break
            }
            sleep 1sec
          }
          if not $ready {
            print -e "rex-auto-resurrect: rex server did not become ready within 10s"
            exit 0
          }
          let live_rows = (
            $ls_out
            | lines
            | skip 1
            | where {|line| ($line | str trim | is-not-empty) }
          )
          if ($live_rows | length) > 0 {
            exit 0
          }
          let state_home = ($env.XDG_STATE_HOME? | default $"($env.HOME)/.local/state")
          let snapshot_file = $"($state_home)/rex-niri/snapshots/local.json"
          if ($snapshot_file | path exists) and ((ls $snapshot_file | get 0.size) > 0b) {
            ^$rex_niri_bin resurrect local --resume-programs
          }
        "%
      in
      let rex_exec_start =
        if cfg.legacy_tailscale_serve then
          "%{p.rex}/bin/rex server run --config /etc/rex/init.lua --extra-listen tailnet-serve://%t/rex/tailnet.sock"
        else
          "%{p.rex}/bin/rex server run --config /etc/rex/init.lua"
      in
      let host_files =
        {
          "aspen-fabric/onix-mesh.json" = {
            text = onix_mesh_json,
            mode = "0644",
          },
          "rex/init.lua" = {
            text = init_lua_text,
            mode = "0644",
          },
          "rex/hosts-seed.nu" = {
            text = seed_script,
            mode = "0755",
          },
          "rex/auto-resurrect.nu" = {
            text = auto_resurrect_script,
            mode = "0755",
          },
        }
        & (
          if cfg.legacy_tailscale_serve then
            {
              "rex/tailscale-serve.nu" = {
                text = serve_script,
                mode = "0755",
              },
            }
          else
            {}
        )
      in
      let host_units =
        if cfg.legacy_tailscale_serve then
          {
            "rex-tailscale-serve.service" = {
              sections = {
                Unit = {
                  Description =
                    if cfg.port_mesh_serve then
                      "Expose personal Rex server via host Tailscale Serve (:%{port_str}, Port Mesh :%{port_mesh_port_str})"
                    else
                      "Expose personal Rex server via host Tailscale Serve (:%{port_str})",
                  After = ["tailscaled.service", "network-online.target"],
                  Wants = ["tailscaled.service", "network-online.target"],
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "yes",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rex/tailscale-serve.nu",
                  Restart = "on-failure",
                  RestartSec = "10s",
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
          packages = [p.rex, p.nushell],
          environment = {
            ONIX_MESH_CONFIG = "/etc/aspen-fabric/onix-mesh.json",
            ONIX_MESH_CONTINUITY_MODE = mode_str,
            ONIX_MESH_DATASPACE_PORT = cfg.dataspace_port,
            ONIX_MESH_CONTINUITY_URL = resolved_local_continuity_url,
            ONIX_MESH_PEERS = peer_urls_csv,
            REX_NIRI_PORT_MESH_BASE_URL = resolved_port_mesh_base_url,
            REX_NIRI_LEGACY_SSH_TUNNELS = legacy_ssh_flag,
          },
          files = host_files,
          units = host_units,
          user_units = {
            "rex.service" = {
              sections = {
                Unit = {
                  Description = "Rex personal terminal server",
                  ConditionUser = cfg.user,
                },
                Service = {
                  Type = "notify",
                  Environment = [
                    "PATH=/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin",
                    "REX_TERM=xterm-256color",
                    "GODEBUG=",
                    "REX_CGROUP_DELEGATED=1",
                    "ONIX_MESH_CONFIG=/etc/aspen-fabric/onix-mesh.json",
                    "ONIX_MESH_CONTINUITY_MODE=%{mode_str}",
                    "ONIX_MESH_DATASPACE_PORT=%{cfg.dataspace_port}",
                    "ONIX_MESH_CONTINUITY_URL=%{resolved_local_continuity_url}",
                    "ONIX_MESH_PEERS=%{peer_urls_csv}",
                    "REX_NIRI_PORT_MESH_BASE_URL=%{resolved_port_mesh_base_url}",
                    "REX_NIRI_LEGACY_SSH_TUNNELS=%{legacy_ssh_flag}",
                  ],
                  ExecStart = rex_exec_start,
                  Restart = "on-failure",
                  RestartSec = "5s",
                  KillMode = "mixed",
                  OOMPolicy = "continue",
                  Delegate = "yes",
                  DelegateSubgroup = "server",
                  "X-RestartIfChanged" = "false",
                  "X-StopIfChanged" = "false",
                },
              },
              wanted_by = ["default.target"],
            },
            "rex-hosts-seed.service" = {
              sections = {
                Unit = {
                  Description = "Seed personal Rex fleet hosts into rex hosts",
                  ConditionUser = cfg.user,
                  After = ["rex.service", "network-online.target"],
                  Wants = ["rex.service"],
                },
                Service = {
                  Type = "oneshot",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rex/hosts-seed.nu",
                  "X-RestartIfChanged" = "false",
                  "X-StopIfChanged" = "false",
                },
              },
              wanted_by = ["default.target"],
            },
            "rex-auto-resurrect.service" = {
              sections = {
                Unit = {
                  Description = "Safely resurrect local rex-niri snapshot when rex starts with zero sessions",
                  ConditionUser = cfg.user,
                  After = ["rex.service"],
                  Wants = ["rex.service"],
                },
                Service = {
                  Type = "oneshot",
                  Environment = [
                    "PATH=/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin",
                  ],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rex/auto-resurrect.nu",
                  "X-RestartIfChanged" = "false",
                  "X-StopIfChanged" = "false",
                },
              },
              wanted_by = ["default.target"],
            },
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let sample =
        (
          impl (
            onix.testing.mock_args {
              service = "rex",
              role_name = 'host,
              instance_name = "rex",
              machine_name = "aspen1",
              settings = defaults,
              packages = {
                coreutils = "/nix/store/coreutils-pkg",
                nushell = "/nix/store/nushell-pkg",
                rex = "/nix/store/rex-pkg",
              },
            }
          )
        ).output.host
      in
      let mesh_doc = std.deserialize 'Json sample.files."aspen-fabric/onix-mesh.json".text in
      let direct_lan_sample =
        (
          impl (
            onix.testing.mock_args {
              service = "rex",
              role_name = 'host,
              instance_name = "rex",
              machine_name = "aspen1",
              settings = defaults & { legacy_tailscale_serve | force = false },
              packages = {
                coreutils = "/nix/store/coreutils-pkg",
                nushell = "/nix/store/nushell-pkg",
                rex = "/nix/store/rex-pkg",
              },
            }
          )
        ).output.host
      in
      let aspen3_sample =
        (
          impl (
            onix.testing.mock_args {
              service = "rex",
              role_name = 'host,
              instance_name = "rex",
              machine_name = "aspen3",
              settings =
                defaults
                & {
                  legacy_tailscale_serve | force = true,
                  port_mesh_serve | force = true,
                  port_mesh_local_port | force = 18080,
                  port_mesh_base_url | force = "https://aspen3-1.bison-tailor.ts.net:7444",
                },
              packages = {
                coreutils = "/nix/store/coreutils-pkg",
                nushell = "/nix/store/nushell-pkg",
                rex = "/nix/store/rex-pkg",
                tailscale = "/nix/store/tailscale-pkg",
              },
            }
          )
        ).output.host
      in
      [
        # Default: Tailscale Serve (:7443) + Lua config (/etc/rex/init.lua) + switch-safety + valid rex endpoints
        !(std.array.elem "tailscale" interface.packages),
        defaults.legacy_tailscale_serve == true,
        sample.packages == ["/nix/store/rex-pkg", "/nix/store/nushell-pkg"],
        sample.user_units."rex.service".sections.Service.ExecStart
        == "/nix/store/rex-pkg/bin/rex server run --config /etc/rex/init.lua --extra-listen tailnet-serve://%t/rex/tailnet.sock",
        sample.user_units."rex.service".sections.Service."X-RestartIfChanged" == "false",
        sample.user_units."rex.service".sections.Service."X-StopIfChanged" == "false",
        sample.user_units."rex.service".sections.Unit.ConditionUser == "brittonr",
        sample.user_units."rex.service".wanted_by == ["default.target"],
        std.record.has_field "rex/init.lua" sample.files,
        std.string.contains "onix_beam" sample.files."rex/init.lua".text,
        std.string.contains "resume.trust.agy" sample.files."rex/init.lua".text,
        std.record.has_field "rex/auto-resurrect.nu" sample.files,
        sample.user_units."rex-auto-resurrect.service".wanted_by == ["default.target"],
        std.string.contains "/run/current-system/sw/bin/tailscale" sample.files."rex/tailscale-serve.nu".text,
        std.string.contains "--https=7443" sample.files."rex/tailscale-serve.nu".text,
        sample.units."rex-tailscale-serve.service".wanted_by == ["multi-user.target"],
        std.string.contains "https://aspen3-1.bison-tailor.ts.net:7443" sample.files."rex/hosts-seed.nu".text,
        std.string.contains "https://britton-desktop.bison-tailor.ts.net:7443" sample.files."rex/hosts-seed.nu".text,
        !(std.string.contains "https://aspen1.bison-tailor.ts.net:7443" sample.files."rex/hosts-seed.nu".text),
        !(std.string.contains "iroh://aspen" sample.files."rex/hosts-seed.nu".text),
        sample.user_units."rex-hosts-seed.service".wanted_by == ["default.target"],
        # Opt-out direct-LAN mode: zero tailnet-serve, valid ssh:// seeds (never invalid iroh:// in rex hosts)
        direct_lan_sample.user_units."rex.service".sections.Service.ExecStart
        == "/nix/store/rex-pkg/bin/rex server run --config /etc/rex/init.lua",
        !(std.record.has_field "rex/tailscale-serve.nu" direct_lan_sample.files),
        !(std.record.has_field "rex-tailscale-serve.service" direct_lan_sample.units),
        std.string.contains "ssh://brittonr@192.168.1.132" direct_lan_sample.files."rex/hosts-seed.nu".text,
        std.string.contains "ssh://brittonr@192.168.1.252" direct_lan_sample.files."rex/hosts-seed.nu".text,
        !(std.string.contains "iroh://aspen" direct_lan_sample.files."rex/hosts-seed.nu".text),
        !(std.string.contains "ts.net" direct_lan_sample.files."rex/hosts-seed.nu".text),
        # Port Mesh Serve (:7444) + explicit base URL (aspen3 profile)
        std.string.contains "--https=7443" aspen3_sample.files."rex/tailscale-serve.nu".text,
        std.string.contains "--https=7444" aspen3_sample.files."rex/tailscale-serve.nu".text,
        std.string.contains "http://127.0.0.1:18080" aspen3_sample.files."rex/tailscale-serve.nu".text,
        aspen3_sample.environment.REX_NIRI_PORT_MESH_BASE_URL == "https://aspen3-1.bison-tailor.ts.net:7444",
        # onix-mesh Dataspace continuity metadata preserved
        mesh_doc.schema == "onix.mesh.continuity.v1",
        mesh_doc.mode == "dataspace",
        mesh_doc.dataspace_port == "onix.mesh.continuity.dataspace.v1",
        mesh_doc.local_continuity_url == "http://127.0.0.1:18090",
        mesh_doc.legacy_ssh_tunnels == false,
        std.array.length mesh_doc.peers == 4,
        !(std.array.any (fun peer => peer.host == "aspen1") mesh_doc.peers),
        sample.environment.ONIX_MESH_CONTINUITY_MODE == "dataspace",
        sample.environment.ONIX_MESH_CONTINUITY_URL == "http://127.0.0.1:18090",
        std.string.contains "iroh://" sample.environment.ONIX_MESH_PEERS,
        std.string.contains ":9436" sample.environment.ONIX_MESH_PEERS,
        !(std.string.contains ":18090" sample.environment.ONIX_MESH_PEERS),
        !(std.string.contains "ts.net" sample.environment.ONIX_MESH_PEERS),
        sample.environment.REX_NIRI_LEGACY_SSH_TUNNELS == "0",
        sample.environment.REX_NIRI_PORT_MESH_BASE_URL == "http://127.0.0.1:18080",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
