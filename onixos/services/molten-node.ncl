# Native OnixOS Molten host node daemon (`molten-node.service`, aliased to
# `molten.service`): bounded host execution replacing legacy per-host Cloud
# Hypervisor Molten VMs (`cloud-hypervisor-molten-vm-*`).
#
# Emits:
# - `/etc/molten/source-gate-trust.json` (`molten-node-source-trust-v1`)
# - Durable `/var/lib/molten` state root + `evidence/` directory
# - Pure Nushell lifecycle scripts (`molten-start.nu`, `molten-bounded-loop.nu`,
#   `molten-stop.nu`) — zero POSIX shell or Python
# - Bounded `molten-node.service` unit + `molten.service` unit alias
#
# Parity target: modules/molten-node/default.nix + molten nixosModules.molten.
fun onix =>
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_node_id = fun v =>
    std.is_string v && std.string.is_match "^node:[A-Za-z0-9][A-Za-z0-9._:-]{0,126}$" v
  in
  let is_blake3_ref = fun v =>
    std.is_string v && std.string.is_match "^blake3:[0-9a-f]{64}$" v
  in
  let is_nix_public_key = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9._-]+:[A-Za-z0-9+/]+=*$" v
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let NodeId = std.contract.from_predicate is_node_id in
  let Blake3Ref = std.contract.from_predicate is_blake3_ref in
  let NixPublicKey = std.contract.from_predicate is_nix_public_key in
  let UncleanRestartPolicy = [| 'deny, 'classify |] in
  let SourceTrustSelection = {
    binding_ref | Blake3Ref,
    policy_ref | Blake3Ref,
    profile_ref | Blake3Ref,
  }
  in
  let forbidden_secret_fields = [
    "private_key",
    "endpoint_private_key",
    "signing_key",
    "secret_key",
    "token",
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
    if std.array.length present_forbidden > 0 then
      'Error { message = "molten-node rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_node_id node_id) then
      'Error { message = "molten-node node_id must match node:<stable-id>, got '%{node_id}'" }
    else if !(is_absolute_path cfg.state_dir) then
      'Error { message = "molten-node state_dir must be an absolute path" }
    else if std.record.has_field "source_trust_file" cfg && !(is_absolute_path cfg.source_trust_file) then
      'Error { message = "molten-node source_trust_file must be an absolute path" }
    else if !(is_nix_public_key cfg.source_trust_public_key) then
      'Error { message = "molten-node source_trust_public_key must be a valid Nix signing public key (name:base64)" }
    else if !(is_blake3_ref cfg.source_trust_selection.binding_ref)
      || !(is_blake3_ref cfg.source_trust_selection.policy_ref)
      || !(is_blake3_ref cfg.source_trust_selection.profile_ref) then
      'Error { message = "molten-node source_trust_selection refs must use blake3:<64-hex> format" }
    else if cfg.max_ticks <= 0 then
      'Error { message = "molten-node max_ticks must be positive" }
    else if cfg.tick_interval_ms < 1 || cfg.tick_interval_ms > 60000 then
      'Error { message = "molten-node tick_interval_ms must be between 1 and 60000" }
    else if cfg.max_requests_per_tick <= 0 then
      'Error { message = "molten-node max_requests_per_tick must be positive" }
    else if cfg.restart_seconds <= 0 then
      'Error { message = "molten-node restart_seconds must be positive" }
    else if cfg.timeout_start_seconds <= 0 then
      'Error { message = "molten-node timeout_start_seconds must be positive" }
    else if cfg.tasks_max <= 0 then
      'Error { message = "molten-node tasks_max must be positive" }
    else
      'Ok
  in
  let unclean_restart_str = fun policy =>
    policy
    |> match {
      'deny => "deny",
      'classify => "classify",
    }
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/molten-node",
        description = "Native OnixOS bounded host Molten daemon (molten-node.service paired with molten.service alias), source-gate-trust.json, /var/lib/molten state root, and pure-Nushell lifecycle scripts.",
        categories = ["fleet", "molten", "runtime"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/molten-node/default.nix; this module emits the native OnixOS systemd-host molten-node.service unit, molten.service alias, source-gate-trust.json, and Nushell bounded execution loop.",
          },
        ],
      },
      packages = [
        "coreutils",
        "molten",
        "nix",
        "nushell",
      ],
      roles.host = {
        user
          | doc "Dedicated system user owning /var/lib/molten and running molten-node.service."
          | onix.UnixName
          | default
          = "molten",
        group
          | doc "Dedicated system group owning /var/lib/molten."
          | onix.UnixName
          | default
          = "molten",
        node_id
          | doc "Canonical Molten node identity in node:<stable-id> syntax (defaults to node:<machine_name>)."
          | NodeId
          | optional,
        state_dir
          | doc "Durable absolute state directory owned by the molten user."
          | AbsolutePath
          | default
          = "/var/lib/molten",
        source_trust_file
          | doc "Optional external path to source-gate-trust.json; when omitted, /etc/molten/source-gate-trust.json is generated from source_trust_public_key and source_trust_selection."
          | AbsolutePath
          | optional,
        source_trust_public_key
          | doc "Committed Nix signing public key (name:base64) pinned in source-gate-trust.json."
          | NixPublicKey
          | default
          = "molten-source-signer-1:elsd9Ov4F0QziSXJt/I4k9r8p2IcfZddTS1Nmll8Sws=",
        source_trust_selection
          | doc "BLAKE3-pinned binding, policy, and profile digests recorded in source-gate-trust.json."
          | SourceTrustSelection
          | default
          = {
            binding_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000",
            policy_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000",
            profile_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000",
          },
        linux_observation_selection
          | doc "Optional signed observation filename relative to state_dir; when set, runs one bounded serve per explicit start."
          | onix.NonEmptyString
          | optional,
        max_ticks
          | doc "Bounded ticks per control-service serve run before the supervised loop recycles."
          | onix.PositiveInteger
          | default
          = 3600,
        tick_interval_ms
          | doc "Idle wait between control-service ticks in milliseconds (1..=60000)."
          | onix.PositiveInteger
          | default
          = 5000,
        max_requests_per_tick
          | doc "Maximum bounded control requests processed per tick."
          | onix.PositiveInteger
          | default
          = 16,
        unclean_restart
          | doc "Policy for previous runs lacking a clean shutdown receipt ('deny or 'classify)."
          | UncleanRestartPolicy
          | default
          = 'deny,
        restart_seconds
          | doc "Delay in seconds before systemd restarts a failed bounded-loop run."
          | onix.PositiveInteger
          | default
          = 5,
        timeout_start_seconds
          | doc "Startup budget in seconds for source-closure measurement and node startup."
          | onix.PositiveInteger
          | default
          = 3600,
        memory_max
          | doc "Bounded systemd cgroup MemoryMax limit for host execution."
          | onix.NonEmptyString
          | default
          = "512M",
        cpu_quota
          | doc "Bounded systemd cgroup CPUQuota limit for host execution."
          | onix.NonEmptyString
          | default
          = "50%",
        tasks_max
          | doc "Bounded systemd cgroup TasksMax limit for host execution."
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
      let node_id =
        if std.record.has_field "node_id" cfg then cfg.node_id else "node:%{args.machine_name}"
      in
      let evidence_dir = "%{cfg.state_dir}/evidence" in
      let generated_trust_path = "/etc/molten/source-gate-trust.json" in
      let trust_source_path =
        if std.record.has_field "source_trust_file" cfg then
          cfg.source_trust_file
        else
          generated_trust_path
      in
      let has_observer = std.record.has_field "linux_observation_selection" cfg in
      let unclean_mode = unclean_restart_str cfg.unclean_restart in
      let source_trust_json =
        std.serialize 'Json {
          schema = "molten-node-source-trust-v1",
          nix = "%{p.nix}/bin/nix",
          output = p.molten,
          public_key = cfg.source_trust_public_key,
          selection = cfg.source_trust_selection,
        }
        ++ "\n"
      in
      let start_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Initialize /var/lib/molten on first boot, install source-gate-trust.json,
          # and run Molten's startup source gate.
          let state = %{nu_quote cfg.state_dir}
          let evidence = %{nu_quote evidence_dir}
          let trust_src = %{nu_quote trust_source_path}
          let trust_dst = ($state | path join "source-gate-trust.json")
          let cfg_file = ($state | path join "config.preserves")

          ^%{p.coreutils}/bin/install -d -m 0700 $state
          ^%{p.coreutils}/bin/install -d -m 0700 $evidence

          if not ($cfg_file | path exists) {
            ^%{p.molten}/bin/molten node init --state-root $state --node-id %{nu_quote node_id} --config-out ($evidence | path join "node-config.preserves") --identity-receipt-out ($evidence | path join "identity.preserves")
          }

          ^%{p.coreutils}/bin/install -m 0600 $trust_src $trust_dst
          ^%{p.molten}/bin/molten node run --state-root $state --unclean-restart %{nu_quote unclean_mode} --startup-out ($evidence | path join "startup.preserves")
        "%
      in
      let observer_arg_nu =
        if has_observer then
          "\"--linux-observation-selection=%{cfg.linux_observation_selection}\""
        else
          ""
      in
      let loop_body_nu =
        if has_observer then
          m%"
            let res = (^%{p.molten}/bin/molten node serve --state-root $state --max-ticks %{std.to_string cfg.max_ticks} --tick-interval-ms %{std.to_string cfg.tick_interval_ms} --stop-marker $stop_marker --max-requests-per-tick %{std.to_string cfg.max_requests_per_tick} --receipt-out $receipt_out %{observer_arg_nu} | complete)
            if $res.exit_code != 0 {
              if ($stop_path | path exists) {
                exit 0
              }
              if ($res.stderr | is-not-empty) { print -e $res.stderr }
              exit $res.exit_code
            }
          "%
        else
          m%"
            while not ($stop_path | path exists) {
              let res = (^%{p.molten}/bin/molten node serve --state-root $state --max-ticks %{std.to_string cfg.max_ticks} --tick-interval-ms %{std.to_string cfg.tick_interval_ms} --stop-marker $stop_marker --max-requests-per-tick %{std.to_string cfg.max_requests_per_tick} --receipt-out $receipt_out | complete)
              if $res.exit_code != 0 {
                if ($stop_path | path exists) {
                  exit 0
                }
                if ($res.stderr | is-not-empty) { print -e $res.stderr }
                exit $res.exit_code
              }
            }
          "%
      in
      let bounded_loop_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Bounded Molten host control-service execution loop.
          let state = %{nu_quote cfg.state_dir}
          let evidence = %{nu_quote evidence_dir}
          let stop_marker = "stop"
          let stop_path = ($state | path join $stop_marker)
          let receipt_out = ($evidence | path join "service.preserves")

          if ($stop_path | path exists) {
            rm -f $stop_path
          }
          %{loop_body_nu}
        "%
      in
      let classify_guard_nu =
        if cfg.unclean_restart == 'classify then
          m%"
            let lock_path = ($state | path join "control" "service" "service.lock.preserves")
            let still_alive = (
              if ($main_pid | is-not-empty) {
                ($"/proc/($main_pid)" | path exists)
              } else {
                false
              }
            )
            if $still_alive or ($lock_path | path exists) {
              print -e "molten: serve run did not end at the stop marker; the next start classifies the run"
              exit 0
            }
          "%
        else
          ""
      in
      let stop_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Signal the bounded Molten loop to stop at the next tick boundary,
          # then record a clean shutdown receipt.
          let state = %{nu_quote cfg.state_dir}
          let evidence = %{nu_quote evidence_dir}
          let stop_path = ($state | path join "stop")
          let main_pid = ($env.MAINPID? | default "" | str trim)

          ^%{p.coreutils}/bin/touch $stop_path

          if ($main_pid | is-not-empty) {
            for _ in 1..200 {
              if not ($"/proc/($main_pid)" | path exists) {
                break
              }
              sleep 100ms
            }
          }
          %{classify_guard_nu}
          ^%{p.molten}/bin/molten node stop --state-root $state --shutdown-out ($evidence | path join "shutdown.preserves") --receipt-out ($evidence | path join "shutdown-control.preserves")
        "%
      in
      let state_dir_service_opts =
        if cfg.state_dir == "/var/lib/molten" then
          {
            StateDirectory = "molten",
            StateDirectoryMode = "0700",
          }
        else
          {}
      in
      let restart_if_changed_opt =
        if has_observer then { X-RestartIfChanged = "false" } else {}
      in
      {
        output.host = {
          packages = [p.molten, p.nushell],
          users."%{cfg.user}" = {
            group = cfg.group,
            home = cfg.state_dir,
            description = "Molten bounded host execution daemon",
          },
          groups."%{cfg.group}" = {},
          tmpfiles = [
            "d %{cfg.state_dir} 0700 %{cfg.user} %{cfg.group} -",
            "d %{evidence_dir} 0700 %{cfg.user} %{cfg.group} -",
          ],
          environment = {
            MOLTEN_STATE_DIR = cfg.state_dir,
            MOLTEN_SOURCE_TRUST_FILE = trust_source_path,
            MOLTEN_NODE_ID = node_id,
          },
          files = {
            "molten/source-gate-trust.json" = {
              text = source_trust_json,
              mode = "0600",
              user = cfg.user,
              group = cfg.group,
            },
            "molten/molten-start.nu" = {
              text = start_script,
              mode = "0755",
            },
            "molten/molten-bounded-loop.nu" = {
              text = bounded_loop_script,
              mode = "0755",
            },
            "molten/molten-stop.nu" = {
              text = stop_script,
              mode = "0755",
            },
          },
          units."molten-node.service" = {
            sections = {
              Unit = {
                Description = "Molten node (bounded host execution)",
                After = ["network-online.target"],
                Wants = ["network-online.target"],
              },
              Service =
                {
                  Type = "simple",
                  User = cfg.user,
                  Group = cfg.group,
                  WorkingDirectory = cfg.state_dir,
                  Environment = ["HOME=%{cfg.state_dir}"],
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/molten/molten-start.nu",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/molten/molten-bounded-loop.nu",
                  ExecStop = "%{p.nushell}/bin/nu --no-config-file /etc/molten/molten-stop.nu",
                  Restart = if has_observer then "no" else "on-failure",
                  RestartSec = std.to_string cfg.restart_seconds,
                  TimeoutStartSec = std.to_string cfg.timeout_start_seconds,
                  TimeoutStopSec = "30",
                  KillMode = "control-group",
                  MemoryMax = cfg.memory_max,
                  CPUQuota = cfg.cpu_quota,
                  TasksMax = std.to_string cfg.tasks_max,
                  ReadWritePaths = [cfg.state_dir],
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  PrivateTmp = "true",
                  NoNewPrivileges = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                }
                & state_dir_service_opts
                & restart_if_changed_opt,
            },
            wanted_by = if has_observer then [] else ["multi-user.target"],
          },
          unit_aliases = {
            "molten.service" = "molten-node.service",
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        molten = "/nix/store/00000000000000000000000000000000-molten-node-source-binding-v2",
        nix = "/nix/store/00000000000000000000000000000000-nix",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "molten-node",
              role_name = 'host,
              instance_name = "molten-node",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run "aspen1" {} in
      let classified = run "aspen3" { unclean_restart | force = 'classify } in
      let observed = run "britton-desktop" { linux_observation_selection = "observer-selection.json" } in
      let trust = std.deserialize 'Json sample.files."molten/source-gate-trust.json".text in
      let unit = sample.units."molten-node.service" in
      let start_nu = sample.files."molten/molten-start.nu".text in
      let loop_nu = sample.files."molten/molten-bounded-loop.nu".text in
      let stop_nu = sample.files."molten/molten-stop.nu".text in
      let plain_cfg = {
        user = "molten",
        group = "molten",
        state_dir = "/var/lib/molten",
        source_trust_public_key = "molten-source-signer-1:elsd9Ov4F0QziSXJt/I4k9r8p2IcfZddTS1Nmll8Sws=",
        source_trust_selection = {
          binding_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000",
          policy_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000",
          profile_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000",
        },
        max_ticks = 3600,
        tick_interval_ms = 5000,
        max_requests_per_tick = 16,
        unclean_restart = 'deny,
        restart_seconds = 5,
        timeout_start_seconds = 3600,
        memory_max = "512M",
        cpu_quota = "50%",
        tasks_max = 128,
      }
      in
      [
        # Positive: primary unit + molten.service alias
        std.record.has_field "molten-node.service" sample.units,
        sample.unit_aliases."molten.service" == "molten-node.service",
        unit.wanted_by == ["multi-user.target"],
        unit.sections.Service.User == "molten",
        unit.sections.Service.Group == "molten",
        unit.sections.Service.WorkingDirectory == "/var/lib/molten",
        unit.sections.Service.StateDirectory == "molten",
        unit.sections.Service.MemoryMax == "512M",
        unit.sections.Service.CPUQuota == "50%",
        unit.sections.Service.TasksMax == "128",
        unit.sections.Service.ReadWritePaths == ["/var/lib/molten"],
        unit.sections.Service.Restart == "on-failure",

        # Positive: source-gate-trust.json & /var/lib/molten
        trust.schema == "molten-node-source-trust-v1",
        trust.nix == "/nix/store/00000000000000000000000000000000-nix/bin/nix",
        trust.output == "/nix/store/00000000000000000000000000000000-molten-node-source-binding-v2",
        trust.public_key == "molten-source-signer-1:elsd9Ov4F0QziSXJt/I4k9r8p2IcfZddTS1Nmll8Sws=",
        std.string.is_match "^blake3:[0-9a-f]{64}$" trust.selection.binding_ref,
        sample.files."molten/source-gate-trust.json".mode == "0600",
        sample.tmpfiles
        == [
          "d /var/lib/molten 0700 molten molten -",
          "d /var/lib/molten/evidence 0700 molten molten -",
        ],
        sample.environment.MOLTEN_STATE_DIR == "/var/lib/molten",
        sample.environment.MOLTEN_SOURCE_TRUST_FILE == "/etc/molten/source-gate-trust.json",
        sample.environment.MOLTEN_NODE_ID == "node:aspen1",

        # Positive: pure Nushell bounded execution scripts (zero bash/sh)
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" start_nu,
        std.string.contains "node:aspen1" start_nu,
        std.string.contains "source-gate-trust.json" start_nu,
        std.string.contains "--unclean-restart \"deny\"" start_nu,
        std.string.contains "--max-ticks 3600" loop_nu,
        std.string.contains "--max-requests-per-tick 16" loop_nu,
        std.string.contains "molten node stop" stop_nu,
        !(std.string.contains "/bin/sh" start_nu),
        !(std.string.contains "/bin/bash" loop_nu),

        # Positive: classify policy and observer-selection single-run mode
        std.string.contains "--unclean-restart \"classify\"" classified.files."molten/molten-start.nu".text,
        std.string.contains "service.lock.preserves" classified.files."molten/molten-stop.nu".text,
        observed.units."molten-node.service".wanted_by == [],
        observed.units."molten-node.service".sections.Service.Restart == "no",
        std.string.contains "--linux-observation-selection=observer-selection.json" observed.files."molten/molten-bounded-loop.nu".text,

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { node_id = "not-canonical" }) "aspen1")
          "node:<stable-id>",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "relative/molten" }) "aspen1")
          "absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key = "forbidden" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { source_trust_public_key | force = "bad-key" }) "aspen1")
          "Nix signing public key",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { source_trust_selection | force = { binding_ref = "sha256:bad", policy_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000", profile_ref = "blake3:0000000000000000000000000000000000000000000000000000000000000000" } }) "aspen1")
          "blake3:<64-hex>",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { tick_interval_ms | force = 99999 }) "aspen1")
          "between 1 and 60000",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
