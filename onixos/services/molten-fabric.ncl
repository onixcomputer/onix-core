# Strictly ZERO-NIX Native OnixOS Molten Aspen fabric daemon (`molten-fabric.service`)
# paired with the pinned fat dual-ISA (`x86_64` + `aarch64`) `.npkg v3` Fleet
# Security TCB CA-store bundle (`noble-fleet-tcb`).
#
# Unlike legacy `molten-node.ncl` (which pulls `"nix"` for Nix-daemon source
# closure measurement), `molten-fabric.ncl` has ZERO `"nix"` package dependency:
# `interface.packages` contains ONLY `["molten", "noble-fleet-tcb"]`.
#
# Emits:
# - Dedicated `molten` system user & group + `/var/lib/molten-fabric` (`StateDirectory = "molten-fabric"`)
# - `/etc/molten/fabric.json` declaring host name, explicit unicast direct-LAN
#   Iroh bind address, admitted Aspen fabric ports (`onix.mesh.continuity.dataspace.v1`,
#   `onix.mesh.drop.v1`, `onix.mesh.lease.v1`, `onix.mesh.lens.v1`,
#   `onix.rising-tide.receipts.v1`, `onix.rising-tide.schedules.v1`), and the
#   pinned CA-store TCB path + `fleet-tcb-pins.json` manifest path
# - `/etc/onixos/fleet-tcb-ca-path` pointing deterministically to `noble-fleet-tcb`
# - Hardened `molten-fabric.service` running idempotent `molten node init`
#   (`ExecStartPre`) and `molten node serve --live-iroh --live-bind <IP:PORT>`
# - Firewall UDP rule opening the configured `live_bind` port
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let is_valid_port_str = fun port_str =>
    if !(std.is_string port_str) || !(std.string.is_match "^[1-9][0-9]{0,4}$" port_str) then
      false
    else
      let port_num = std.string.to_number port_str in
      port_num >= 1 && port_num <= 65535
  in
  let is_valid_ipv4 = fun ip =>
    let octets = std.string.split "." ip in
    std.array.length octets == 4
    && (
      octets
      |> std.array.all (fun oct =>
        std.string.is_match "^(0|[1-9][0-9]{0,2})$" oct
        && std.string.to_number oct <= 255
      )
    )
  in
  # Live `molten node serve --live-bind <IP:PORT>` explicitly refuses wildcard
  # (`0.0.0.0`, `::`), multicast, and port-0 addresses. Allow explicit unicast
  # loopback (`127.0.0.1:<port>`) or direct RFC1918 LAN IPv4 (`<lan_ip>:<port>`),
  # rejecting wildcards, port 0, and Tailscale CGNAT (`100.64.0.0/10`).
  let is_valid_live_bind = fun v =>
    if !(std.is_string v) || std.string.length v < 3 || std.string.is_match "[\\s\\n\\r]" v then
      false
    else if std.string.is_match "^[0-9.]+:[1-9][0-9]{0,4}$" v then
      let parts = std.string.split ":" v in
      let ip = std.array.at 0 parts in
      let port_str = std.array.at 1 parts in
      std.array.length parts == 2
      && is_valid_ipv4 ip
      && ip != "0.0.0.0"
      && (ip == "127.0.0.1" || fleet.is_direct_lan_ipv4 ip)
      && is_valid_port_str port_str
    else
      false
  in
  let extract_socket_port = fun addr =>
    let parts = std.string.split ":" addr in
    std.string.to_number (std.array.last parts)
  in
  let is_valid_state_dir = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[^\\s\\n\\r]+$" v
    && !(std.string.is_match "/$" v)
    && !(credentials.has_path_traversal v)
    && !(credentials.is_forbidden_secret_path v)
    && !(std.string.is_match "^/nix/store(/|$)" v)
  in
  let is_node_id = fun v =>
    std.is_string v && std.string.is_match "^node:[A-Za-z0-9][A-Za-z0-9._:-]{0,126}$" v
  in
  let is_lan_interface = fun v =>
    std.is_string v
    && std.string.length v > 0
    && v != "tailscale0"
    && !(std.string.is_match "[\\s\\n\\r]" v)
  in
  let is_fabric_port_id = fun v =>
    std.is_string v && std.string.is_match "^[a-z0-9][a-z0-9._-]{1,126}\\.v[0-9]+$" v
  in
  let LiveBindAddr =
    std.contract.custom (fun label value =>
      if is_valid_live_bind value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid live_bind '%{std.to_string value}': expected explicit unicast 127.0.0.1:<port> or RFC1918 LAN IPv4:<port> (wildcards 0.0.0.0/::, port 0, and Tailscale CGNAT 100.64.0.0/10 are refused)"
        |> std.contract.blame
    )
  in
  let StateDirPath =
    std.contract.custom (fun label value =>
      if is_valid_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_dir '%{std.to_string value}': must be a non-root, non-store, traversal-free absolute path without trailing '/' or /run/secrets"
        |> std.contract.blame
    )
  in
  let NodeId = std.contract.from_predicate is_node_id in
  let LanInterface = std.contract.from_predicate is_lan_interface in
  let FabricPortId = std.contract.from_predicate is_fabric_port_id in
  let default_admitted_ports = [
    "onix.mesh.continuity.dataspace.v1",
    "onix.mesh.drop.v1",
    "onix.mesh.lease.v1",
    "onix.mesh.lens.v1",
    "onix.rising-tide.receipts.v1",
    "onix.rising-tide.schedules.v1",
  ]
  in
  let default_fleet_tcb_manifest_blake3 =
    "611e7831d72e8be615d37b921f78b26283e150e416b40ed6dd673e5028e7fe69"
  in
  let forbidden_secret_fields = [
    "private_key",
    "endpoint_private_key",
    "signing_key",
    "secret_key",
    "token",
    "password",
    "ucan",
    "cookie",
  ]
  in
  let _validate_settings_impl = fun cfg machine_name =>
    let node_id =
      if std.record.has_field "node_id" cfg then cfg.node_id else "node:%{machine_name}"
    in
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let has_lan_interface = std.record.has_field "lan_interface" cfg in
    let has_trusted_pubkeys = std.record.has_field "trusted_source_gate_pubkeys" cfg in
    if std.array.length present_forbidden > 0 then
      'Error { message = "molten-fabric rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_node_id node_id) then
      'Error { message = "molten-fabric node_id must match node:<stable-id>, got '%{node_id}'" }
    else if !(is_valid_state_dir cfg.state_dir) then
      'Error { message = "molten-fabric state_dir must be a non-root, non-store, traversal-free absolute path" }
    else if !(is_valid_live_bind cfg.live_bind) then
      'Error { message = "molten-fabric live_bind '%{std.to_string cfg.live_bind}' must be explicit unicast 127.0.0.1:<port> or RFC1918 LAN IPv4:<port> (wildcards, port 0, and CGNAT are refused)" }
    else if has_lan_interface && !(is_lan_interface cfg.lan_interface) then
      'Error { message = "molten-fabric lan_interface must be a physical LAN interface and never tailscale0" }
    else if has_trusted_pubkeys && (!(std.is_array cfg.trusted_source_gate_pubkeys) || std.array.length cfg.trusted_source_gate_pubkeys == 0) then
      'Error { message = "molten-fabric trusted_source_gate_pubkeys must be a non-empty array of 64-lowercase-hex Ed25519 public keys" }
    else if has_trusted_pubkeys && (cfg.trusted_source_gate_pubkeys |> std.array.any (fun k => !(fleet.is_lower_hex64 k))) then
      'Error { message = "molten-fabric trusted_source_gate_pubkeys entries must be 64-lowercase-hex Ed25519 public keys" }
    else if has_trusted_pubkeys && fleet.has_duplicates cfg.trusted_source_gate_pubkeys then
      'Error { message = "molten-fabric trusted_source_gate_pubkeys must not contain duplicates" }
    else if !(fleet.is_lower_hex64 cfg.fleet_tcb_manifest_blake3) then
      'Error { message = "molten-fabric fleet_tcb_manifest_blake3 must be a 64-lowercase-hex BLAKE3 digest" }
    else if !(std.is_array cfg.admitted_ports) || std.array.length cfg.admitted_ports == 0 then
      'Error { message = "molten-fabric admitted_ports must be a non-empty array of versioned Aspen fabric port IDs" }
    else if cfg.admitted_ports |> std.array.any (fun port_id => !(is_fabric_port_id port_id)) then
      'Error { message = "molten-fabric admitted_ports entries must match <namespace>.v<N>" }
    else if fleet.has_duplicates cfg.admitted_ports then
      'Error { message = "molten-fabric admitted_ports must not contain duplicates" }
    else if cfg.live_max_events < 1 || cfg.live_max_events > 4096 then
      'Error { message = "molten-fabric live_max_events must be between 1 and 4096" }
    else if cfg.live_event_timeout_ms < 1 || cfg.live_event_timeout_ms > 1800000 then
      'Error { message = "molten-fabric live_event_timeout_ms must be between 1 and 1800000" }
    else if cfg.max_requests_per_tick <= 0 then
      'Error { message = "molten-fabric max_requests_per_tick must be positive" }
    else if cfg.tasks_max <= 0 then
      'Error { message = "molten-fabric tasks_max must be positive" }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/molten-fabric",
        description = "Strictly zero-Nix OnixOS Molten Aspen fabric daemon (molten-fabric.service), direct-LAN Iroh live listener, /etc/molten/fabric.json, and pinned dual-ISA .npkg v3 Fleet Security TCB CA-store bundle (/etc/onixos/fleet-tcb-ca-path).",
        categories = ["fleet", "molten", "fabric", "security"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native zero-Nix OnixOS systemd-host Molten Aspen fabric service and verified Fleet Security TCB CA-store binding.",
          },
        ],
      },
      packages = [
        "molten",
        "noble-fleet-tcb",
        "nushell",
      ],
      roles.host = {
        user
          | doc "Dedicated unprivileged system user owning state_dir and running molten-fabric.service."
          | onix.UnixName
          | default
          = "molten",
        group
          | doc "Dedicated system group owning state_dir."
          | onix.UnixName
          | default
          = "molten",
        node_id
          | doc "Canonical Molten node identity in node:<stable-id> syntax (defaults to node:<machine_name>)."
          | NodeId
          | optional,
        state_dir
          | doc "Durable non-store state root for Molten fabric identity, ticket, and control state."
          | StateDirPath
          | default
          = "/var/lib/molten-fabric",
        live_bind
          | doc "Explicit unicast IP:PORT for `molten node serve --live-iroh --live-bind` (127.0.0.1:<port> or RFC1918 direct-LAN IPv4:<port>; wildcards and port 0 are refused by molten)."
          | LiveBindAddr
          | default
          = "127.0.0.1:9444",
        lan_interface
          | doc "Optional physical LAN interface (e.g. enp191s0, end0) scoping the UDP firewall rule (tailscale0 is forbidden)."
          | LanInterface
          | optional,
        admitted_ports
          | doc "Admitted Aspen fabric protocol ports published in /etc/molten/fabric.json."
          | Array FabricPortId
          | default
          = default_admitted_ports,
        trusted_source_gate_pubkeys
          | doc "Optional non-empty array of 64-lowercase-hex Ed25519 operator public keys written as a real non-symlink file to /etc/molten/trusted-source-gate-pubkeys.json (mode 0644)."
          | Array fleet.LowerHex64
          | optional,
        fleet_tcb_manifest_blake3
          | doc "Pinned 64-lowercase-hex BLAKE3 digest of fleet-tcb-pins.json written to /etc/onixos/fleet-tcb-manifest-blake3 (mode 0644) and exported via ONIX_FLEET_TCB_MANIFEST_BLAKE3."
          | fleet.LowerHex64
          | default
          = default_fleet_tcb_manifest_blake3,
        live_max_events
          | doc "Bounded `--live-max-events` budget per serve run (1..=4096, matching molten MAX_CONTROL_LIVE_LISTENER_EVENTS)."
          | onix.PositiveInteger
          | default
          = 4096,
        live_event_timeout_ms
          | doc "Idle timeout in milliseconds for `--live-event-timeout-ms` (1..=1800000). Default 10000ms keeps bounded serve windows responsive to stop-marker shutdown within TimeoutStopSec=30s."
          | onix.PositiveInteger
          | default
          = 10000,
        max_requests_per_tick
          | doc "Maximum bounded control requests processed per tick (`--max-requests-per-tick`)."
          | onix.PositiveInteger
          | default
          = 64,
        memory_max
          | doc "Bounded systemd cgroup MemoryMax limit."
          | onix.NonEmptyString
          | default
          = "512M",
        cpu_quota
          | doc "Bounded systemd cgroup CPUQuota limit."
          | onix.NonEmptyString
          | default
          = "50%",
        tasks_max
          | doc "Bounded systemd cgroup TasksMax limit."
          | onix.PositiveInteger
          | default
          = 128,
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _validated =
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      if !_validated then
        std.fail_with "unreachable"
      else
        let resolved_node_id =
        if std.record.has_field "node_id" cfg then cfg.node_id else "node:%{args.machine_name}"
      in
      let resolved_live_port = extract_socket_port cfg.live_bind in
      let has_trusted_pubkeys = std.record.has_field "trusted_source_gate_pubkeys" cfg in
      let tcb_ca_path = p."noble-fleet-tcb" in
      let tcb_manifest_path = "%{tcb_ca_path}/fleet-tcb-pins.json" in
      let fabric_config_json =
        std.serialize 'Json {
          schema = "molten.fabric.config.v1",
          host = args.machine_name,
          node_id = resolved_node_id,
          state_root = cfg.state_dir,
          live_bind = cfg.live_bind,
          live_port = resolved_live_port,
          transport = "iroh-direct-lan",
          admitted_ports = cfg.admitted_ports,
          hardware_quorum = {
            enabled = true,
            threshold = 2,
            authenticators = [
              { id = "iphone-se-duo", kind = "secure-enclave" },
              { id = "yubikey-fido2", kind = "fido2" },
            ],
          },
          fleet_tcb = {
            ca_store_path = tcb_ca_path,
            manifest_path = tcb_manifest_path,
            manifest_blake3 = cfg.fleet_tcb_manifest_blake3,
          },
        }
        ++ "\n"
      in
      let trusted_pubkeys_files =
        if has_trusted_pubkeys then
          {
            "molten/trusted-source-gate-pubkeys.json" = {
              text =
                std.serialize 'Json {
                  schema = "molten-trusted-source-gate-pubkeys-v1",
                  ed25519_public_keys = cfg.trusted_source_gate_pubkeys,
                }
                ++ "\n",
              mode = "0644",
            },
          }
        else
          {}
      in
      let state_dir_service_opts =
        if cfg.state_dir == "/var/lib/molten-fabric" then
          {
            StateDirectory = "molten-fabric",
            StateDirectoryMode = "0700",
          }
        else
          {}
      in
      let firewall_cfg =
        if std.record.has_field "lan_interface" cfg then
          {
            interfaces."%{cfg.lan_interface}".allowed_udp_ports = [resolved_live_port],
          }
        else
          {
            allowed_udp_ports = [resolved_live_port],
          }
      in
      let start_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Idempotent Molten Aspen fabric bootstrap + receipted startup admission.
          let state_dir = "%{cfg.state_dir}"
          let evidence_dir = $"($state_dir)/evidence"
          mkdir $evidence_dir
          if not ($"($state_dir)/config.preserves" | path exists) {
            ^"%{p.molten}/bin/molten" node init --state-root $state_dir --node-id "%{resolved_node_id}" --config-out $"($evidence_dir)/node-config.preserves" --identity-receipt-out $"($evidence_dir)/identity.preserves"
          }
          ^"%{p.molten}/bin/molten" node run --state-root $state_dir --unclean-restart classify --startup-out $"($evidence_dir)/startup.preserves"
        "%
      in
      let serve_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Continuous bounded Molten Aspen fabric direct-LAN Iroh control loop.
          let state_dir = "%{cfg.state_dir}"
          let evidence_dir = $"($state_dir)/evidence"
          let stop_file = $"($state_dir)/stop"
          mkdir $evidence_dir
          if ($stop_file | path exists) {
            rm $stop_file
          }
          while not ($stop_file | path exists) {
            let res = (do {
              ^"%{p.molten}/bin/molten" node serve --state-root $state_dir --max-ticks 3600 --tick-interval-ms 5000 --stop-marker stop --live-iroh --live-bind "%{cfg.live_bind}" --live-max-events %{std.to_string cfg.live_max_events} --live-event-timeout-ms %{std.to_string cfg.live_event_timeout_ms} --max-requests-per-tick %{std.to_string cfg.max_requests_per_tick} --live-ticket-out $"($state_dir)/live-ticket.preserves" --receipt-out $"($evidence_dir)/service.preserves"
            } | complete)
            if ($res.stdout | is-not-empty) { print -n $res.stdout }
            if ($res.stderr | is-not-empty) { print -e -n $res.stderr }
            if $res.exit_code != 0 {
              if ($stop_file | path exists) {
                exit 0
              }
              exit $res.exit_code
            }
          }
        "%
      in
      let stop_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Clean stop-marker handoff + receipted `molten node stop` shutdown.
          let state_dir = "%{cfg.state_dir}"
          let evidence_dir = $"($state_dir)/evidence"
          let stop_file = $"($state_dir)/stop"
          let lock_file = $"($state_dir)/control/service/service.lock.preserves"
          mkdir $evidence_dir
          "" | save --force $stop_file
          let main_pid = ($env.MAINPID? | default "")
          if ($main_pid | is-not-empty) {
            mut waited = 0
            while $waited < 200 and ($"/proc/($main_pid)" | path exists) {
              sleep 100ms
              $waited = $waited + 1
            }
          }
          if (($main_pid | is-not-empty) and ($"/proc/($main_pid)" | path exists)) or ($lock_file | path exists) {
            print -e "molten-fabric: serve run did not end at stop marker; next start will classify the run"
            exit 0
          }
          ^"%{p.molten}/bin/molten" node stop --state-root $state_dir --shutdown-out $"($evidence_dir)/shutdown.preserves" --receipt-out $"($evidence_dir)/shutdown-control.preserves"
        "%
      in
      {
        output.host = {
          packages = [p.molten, tcb_ca_path, p.nushell],
          users."%{cfg.user}" = {
            group = cfg.group,
            home = cfg.state_dir,
            description = "Molten Aspen fabric daemon",
          },
          groups."%{cfg.group}" = {},
          tmpfiles = [
            "d %{cfg.state_dir} 0700 %{cfg.user} %{cfg.group} -",
          ],
          environment = {
            MOLTEN_FABRIC_CONFIG = "/etc/molten/fabric.json",
            MOLTEN_FABRIC_STATE_DIR = cfg.state_dir,
            ONIXOS_FLEET_TCB_CA_PATH = tcb_ca_path,
            ONIXOS_FLEET_TCB_MANIFEST = tcb_manifest_path,
            ONIX_FLEET_TCB_MANIFEST_BLAKE3 = cfg.fleet_tcb_manifest_blake3,
          },
          files =
            {
              "molten/fabric.json".text = fabric_config_json,
              "molten/fabric-start.nu" = {
                text = start_script,
                mode = "0755",
              },
              "molten/fabric-serve.nu" = {
                text = serve_script,
                mode = "0755",
              },
              "molten/fabric-stop.nu" = {
                text = stop_script,
                mode = "0755",
              },
              "onixos/fleet-tcb-ca-path".text = "%{tcb_ca_path}\n",
              "onixos/fleet-tcb-manifest-blake3" = {
                text = "%{cfg.fleet_tcb_manifest_blake3}\n",
                mode = "0644",
              },
            }
            & trusted_pubkeys_files,
          units."molten-fabric.service" = {
            sections = {
              Unit = {
                Description = "Molten Aspen fabric daemon (zero-Nix direct-LAN Iroh + verified Fleet TCB)",
                After = ["network-online.target"],
                Wants = ["network-online.target"],
                ConditionPathExists = "%{cfg.state_dir}/source-gate-trust.json",
                StartLimitBurst = "5",
                StartLimitIntervalSec = "60s",
              },
              Service =
                {
                  Type = "simple",
                  User = cfg.user,
                  Group = cfg.group,
                  WorkingDirectory = cfg.state_dir,
                  Environment = [
                    "HOME=%{cfg.state_dir}",
                    "MOLTEN_FABRIC_CONFIG=/etc/molten/fabric.json",
                    "ONIXOS_FLEET_TCB_CA_PATH=%{tcb_ca_path}",
                    "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{cfg.fleet_tcb_manifest_blake3}",
                  ],
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/molten/fabric-start.nu",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/molten/fabric-serve.nu",
                  ExecStop = "%{p.nushell}/bin/nu --no-config-file /etc/molten/fabric-stop.nu",
                  KillMode = "control-group",
                  Restart = "on-failure",
                  RestartSec = "5s",
                  TimeoutStartSec = "25s",
                  TimeoutStopSec = "30s",
                  UMask = "0077",
                  MemoryMax = cfg.memory_max,
                  CPUQuota = cfg.cpu_quota,
                  TasksMax = std.to_string cfg.tasks_max,
                  ReadWritePaths = [cfg.state_dir],
                  ReadOnlyPaths =
                    [
                      "/etc/molten/fabric.json",
                      "/etc/molten/fabric-start.nu",
                      "/etc/molten/fabric-serve.nu",
                      "/etc/molten/fabric-stop.nu",
                      "/etc/onixos/fleet-tcb-ca-path",
                      "/etc/onixos/fleet-tcb-manifest-blake3",
                      tcb_ca_path,
                    ]
                    @ (if has_trusted_pubkeys then ["/etc/molten/trusted-source-gate-pubkeys.json"] else []),
                  InaccessiblePaths = ["/run/secrets"],
                  ProtectSystem = "strict",
                  NoNewPrivileges = "yes",
                  ProtectHome = "yes",
                  PrivateTmp = "yes",
                  PrivateDevices = "yes",
                  ProtectKernelTunables = "yes",
                  ProtectKernelModules = "yes",
                  ProtectControlGroups = "yes",
                  RestrictSUIDSGID = "yes",
                  LockPersonality = "yes",
                  RestrictRealtime = "yes",
                  RestrictNamespaces = "yes",
                  RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
                  SystemCallArchitectures = "native",
                }
                & state_dir_service_opts,
            },
            wanted_by = ["multi-user.target"],
          },
          firewall = firewall_cfg,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_tcb = "/nix/store/dh6f7g3yl5x7zvnbsdz5f2ax0yzfmlq9-noble-fleet-tcb-npkg-v3-74855007" in
      let mock_molten = "/nix/store/2m4q97mg17d10vjj6jsqxc9chyq4347w-molten-765772f24-x86_64" in
      let mock_nushell = "/nix/store/00000000000000000000000000000000-nushell" in
      let mock_pkgs = {
        molten = mock_molten,
        "noble-fleet-tcb" = mock_tcb,
        nushell = mock_nushell,
      }
      in
      let run = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "molten-fabric",
              role_name = 'host,
              instance_name = "molten-fabric",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let aspen2_pubkey = "cdd2549a01e9a435a9758e4313a77cab8014a8ec53f94f8ab6ab97e0a7f3e68f" in
      let mac_pubkey = "0c62654d0395ca3c1a376be9c0f2af182381d4b3c9e95b3eaed4ba5964f70f7e" in
      let sample = run "aspen2" {} in
      let lan_sample =
        run "aspen2" {
          live_bind | force = "192.168.1.130:9444",
          lan_interface = "enp191s0",
          trusted_source_gate_pubkeys = [aspen2_pubkey],
        }
      in
      let mac_sample =
        run "britton-mac-pro" {
          live_bind | force = "192.168.1.52:9444",
          lan_interface = "end0",
          trusted_source_gate_pubkeys = [mac_pubkey],
        }
      in
      let fabric_doc = std.deserialize 'Json lan_sample.files."molten/fabric.json".text in
      let pubkeys_doc = std.deserialize 'Json lan_sample.files."molten/trusted-source-gate-pubkeys.json".text in
      let unit_sec = lan_sample.units."molten-fabric.service".sections.Unit in
      let svc = lan_sample.units."molten-fabric.service".sections.Service in
      let has_nix_pkg = fun pkg =>
        pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg
      in
      let plain_cfg = {
        user = "molten",
        group = "molten",
        state_dir = "/var/lib/molten-fabric",
        live_bind = "192.168.1.130:9444",
        lan_interface = "enp191s0",
        admitted_ports = default_admitted_ports,
        trusted_source_gate_pubkeys = [aspen2_pubkey],
        fleet_tcb_manifest_blake3 = default_fleet_tcb_manifest_blake3,
        live_max_events = 4096,
        live_event_timeout_ms = 60000,
        max_requests_per_tick = 64,
        memory_max = "512M",
        cpu_quota = "50%",
        tasks_max = 128,
      }
      in
      [
        # Strictly ZERO-NIX package surface (ONLY molten + noble-fleet-tcb + nushell)
        interface.packages == ["molten", "noble-fleet-tcb", "nushell"],
        !(std.array.any has_nix_pkg interface.packages),
        std.is_string (std.serialize 'Json interface.roles.host),
        sample.packages == [mock_molten, mock_tcb, mock_nushell],
        # User, group, and StateDirectory
        lan_sample.users.molten.group == "molten",
        lan_sample.users.molten.home == "/var/lib/molten-fabric",
        std.record.has_field "molten" lan_sample.groups,
        lan_sample.tmpfiles == ["d /var/lib/molten-fabric 0700 molten molten -"],
        svc.StateDirectory == "molten-fabric",
        svc.StateDirectoryMode == "0700",
        # Valid /etc/molten/fabric.json with host, direct-LAN bind, all 6 admitted ports, hardware_quorum, and pinned TCB paths
        fabric_doc.schema == "molten.fabric.config.v1",
        fabric_doc.host == "aspen2",
        fabric_doc.node_id == "node:aspen2",
        fabric_doc.state_root == "/var/lib/molten-fabric",
        fabric_doc.live_bind == "192.168.1.130:9444",
        fabric_doc.live_port == 9444,
        fabric_doc.transport == "iroh-direct-lan",
        fabric_doc.hardware_quorum.enabled == true,
        fabric_doc.hardware_quorum.threshold == 2,
        std.array.length fabric_doc.hardware_quorum.authenticators == 2,
        fabric_doc.admitted_ports
        == [
          "onix.mesh.continuity.dataspace.v1",
          "onix.mesh.drop.v1",
          "onix.mesh.lease.v1",
          "onix.mesh.lens.v1",
          "onix.rising-tide.receipts.v1",
          "onix.rising-tide.schedules.v1",
        ],
        std.array.elem "onix.mesh.continuity.dataspace.v1" fabric_doc.admitted_ports,
        std.array.elem "onix.mesh.drop.v1" fabric_doc.admitted_ports,
        std.array.elem "onix.mesh.lease.v1" fabric_doc.admitted_ports,
        std.array.elem "onix.mesh.lens.v1" fabric_doc.admitted_ports,
        std.array.elem "onix.rising-tide.receipts.v1" fabric_doc.admitted_ports,
        std.array.elem "onix.rising-tide.schedules.v1" fabric_doc.admitted_ports,
        fabric_doc.fleet_tcb.ca_store_path == mock_tcb,
        fabric_doc.fleet_tcb.manifest_path == "%{mock_tcb}/fleet-tcb-pins.json",
        fabric_doc.fleet_tcb.manifest_blake3 == default_fleet_tcb_manifest_blake3,
        # Declarative trusted-source-gate-pubkeys.json (mode 0644, real non-symlink file) + ReadOnlyPaths
        !(std.record.has_field "molten/trusted-source-gate-pubkeys.json" sample.files),
        lan_sample.files."molten/trusted-source-gate-pubkeys.json".mode == "0644",
        pubkeys_doc.schema == "molten-trusted-source-gate-pubkeys-v1",
        pubkeys_doc.ed25519_public_keys == [aspen2_pubkey],
        std.array.elem "/etc/molten/trusted-source-gate-pubkeys.json" svc.ReadOnlyPaths,
        !(std.array.elem "/etc/molten/trusted-source-gate-pubkeys.json" sample.units."molten-fabric.service".sections.Service.ReadOnlyPaths),
        # Deterministic /etc/onixos/fleet-tcb-ca-path & /etc/onixos/fleet-tcb-manifest-blake3 pins
        lan_sample.files."onixos/fleet-tcb-ca-path".text == "%{mock_tcb}\n",
        lan_sample.files."onixos/fleet-tcb-manifest-blake3".mode == "0644",
        lan_sample.files."onixos/fleet-tcb-manifest-blake3".text == "%{default_fleet_tcb_manifest_blake3}\n",
        std.array.elem "/etc/onixos/fleet-tcb-manifest-blake3" svc.ReadOnlyPaths,
        lan_sample.environment.ONIXOS_FLEET_TCB_CA_PATH == mock_tcb,
        lan_sample.environment.ONIXOS_FLEET_TCB_MANIFEST == "%{mock_tcb}/fleet-tcb-pins.json",
        lan_sample.environment.ONIX_FLEET_TCB_MANIFEST_BLAKE3 == default_fleet_tcb_manifest_blake3,
        std.array.elem "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{default_fleet_tcb_manifest_blake3}" svc.Environment,
        # Activation-safe timeouts and restart burst bounds
        svc.TimeoutStartSec == "25s",
        unit_sec.StartLimitBurst == "5",
        unit_sec.StartLimitIntervalSec == "60s",
        # Verified live molten CLI lifecycle (init -> run -> serve loop -> clean stop) + strict systemd hardening
        svc.ExecStartPre == "%{mock_nushell}/bin/nu --no-config-file /etc/molten/fabric-start.nu",
        svc.ExecStart == "%{mock_nushell}/bin/nu --no-config-file /etc/molten/fabric-serve.nu",
        svc.ExecStop == "%{mock_nushell}/bin/nu --no-config-file /etc/molten/fabric-stop.nu",
        std.string.contains "node init --state-root $state_dir --node-id \"node:aspen2\"" lan_sample.files."molten/fabric-start.nu".text,
        std.string.contains "node run --state-root $state_dir --unclean-restart classify" lan_sample.files."molten/fabric-start.nu".text,
        std.string.contains "node serve --state-root $state_dir --max-ticks 3600 --tick-interval-ms 5000 --stop-marker stop --live-iroh --live-bind \"192.168.1.130:9444\"" lan_sample.files."molten/fabric-serve.nu".text,
        std.string.contains "node stop --state-root $state_dir" lan_sample.files."molten/fabric-stop.nu".text,
        svc.ProtectSystem == "strict",
        svc.NoNewPrivileges == "yes",
        svc.ProtectHome == "yes",
        svc.PrivateTmp == "yes",
        svc.PrivateDevices == "yes",
        svc.RestrictSUIDSGID == "yes",
        svc.LockPersonality == "yes",
        svc.InaccessiblePaths == ["/run/secrets"],
        lan_sample.units."molten-fabric.service".wanted_by == ["multi-user.target"],
        # Firewall UDP rule opened for configured live_bind port
        sample.firewall.allowed_udp_ports == [9444],
        lan_sample.firewall.interfaces.enp191s0.allowed_udp_ports == [9444],
        mac_sample.firewall.interfaces.end0.allowed_udp_ports == [9444],
        # Zero Clan vars / dangling credentials
        credentials.assert_zero_clan_vars { host = lan_sample },
        credentials.assert_no_dangling_credentials { host = lan_sample },
        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen2"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { live_bind | force = "0.0.0.0:9444" }) "aspen2")
          "wildcards",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { live_bind | force = "192.168.1.130:0" }) "aspen2")
          "port 0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { live_bind | force = "100.82.25.30:9444" }) "aspen2")
          "CGNAT",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lan_interface | force = "tailscale0" }) "aspen2")
          "tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key = "forbidden" }) "aspen2")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "/var/lib/../etc" }) "aspen2")
          "traversal-free",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { admitted_ports | force = [] }) "aspen2")
          "non-empty array",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { trusted_source_gate_pubkeys | force = [] }) "aspen2")
          "non-empty array",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { trusted_source_gate_pubkeys | force = ["not-hex"] }) "aspen2")
          "64-lowercase-hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { trusted_source_gate_pubkeys | force = [aspen2_pubkey, aspen2_pubkey] }) "aspen2")
          "duplicates",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { fleet_tcb_manifest_blake3 | force = "BADHEX" }) "aspen2")
          "64-lowercase-hex",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
