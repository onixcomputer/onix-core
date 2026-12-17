# Native Zero-Nix OnixOS `systemd-host` Tenstorrent Blackhole P150x2 Stack.
#
# Parity target:
#   - inventory/tags/tenstorrent/default.nix (tt-kmd, udev, 1GiB hugepages)
#   - inputs.tenstorrent-nix/nixos/module.nix + qwen38-tt-model-switch.nix
#   - machines/britton-desktop/configuration.nix (`qwen38-p150x2`,
#     `tt-model-owner`, `ttwkv7-owner-control`, `tt-vibethinker-benchmark`,
#     CPU `llamacpp-server-supra-router` on :13306)
#
# Zero-Nix / pure-Nushell invariants:
#   - Zero `nix` / `nix-store` packages or gcroots.
#   - Zero Clan `vars/` artifacts.
#   - Pure Nickel + Nushell helpers (zero Bash/POSIX shell scripts).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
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
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeToken = std.contract.from_predicate is_safe_token in

  let _validate_settings_impl = fun cfg =>
    if cfg.access_policy != "permissive" && cfg.access_policy != "group-restricted" then
      'Error { message = "tenstorrent-p150x2: access_policy must be 'permissive' or 'group-restricted'" }
    else if cfg.continuous_slot_profile != "b4" && cfg.continuous_slot_profile != "b8" then
      'Error { message = "tenstorrent-p150x2: continuous_slot_profile must be 'b4' or 'b8'" }
    else if cfg.operator_user == "" || cfg.operator_user == "ALL" then
      'Error { message = "tenstorrent-p150x2: operator_user must name one concrete user" }
    else if cfg.qwen_enable && std.array.length cfg.qwen_conflicting_units == 0 then
      'Error { message = "tenstorrent-p150x2: qwen_conflicting_units must declare competing device owners" }
    else if cfg.qwen_port == cfg.supra_port then
      'Error { message = "tenstorrent-p150x2: qwen_port and supra_port must be distinct" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/tenstorrent-p150x2",
        description = "Zero-Nix native OnixOS Tenstorrent Blackhole P150x2 stack: tt-kmd module/udev, 1GiB hugepages, receipt-bound qwen38-p150x2.service, tt-model-owner switch & lease reconciler, ttwkv7-owner-control, tt-vibethinker-benchmark, and CPU llamacpp-server-supra-router (:13306).",
        categories = ["ai", "llm", "hardware", "tenstorrent"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host Tenstorrent KMD/udev/hugepages units, Qwen3.8-27B P150x2 owner unit, tt-model-owner sudoers, benchmark orchestrator, and CPU Supra-Router-51M service.",
          },
        ],
      },
      packages = [
        "coreutils",
        "llama-cpp",
        "llama-cpp-metalium",
        "lsof",
        "nushell",
        "pciutils",
        "qwen38",
        "systemd",
        "tt-kmd",
        "tt-metal",
        "tt-model",
        "tt-model-owner",
        "tt-smi",
        "tt-vibethinker-bench",
        "ttwkv7-owner-control",
      ],
      roles.host =
        {
          operator_user
            | doc "Single operator user granted narrow NOPASSWD access to tt-model-owner and ttwkv7-owner-control commands."
            | onix.UnixName
            | default
            = "brittonr",
          device_group
            | doc "System group owning /dev/tenstorrent/* devices and hugepages."
            | onix.UnixName
            | default
            = "tenstorrent",
          access_policy
            | doc "Device/hugepage access policy: 'permissive' (0666/0777) or 'group-restricted' (0660/0770)."
            | SafeToken
            | default
            = "permissive",
          mesh_name
            | doc "Tenstorrent mesh graph descriptor stem (e.g. p150_x2)."
            | SafeToken
            | default
            = "p150_x2",

          # Receipt-bound Qwen3.8-27B P150x2 owner service
          qwen_enable | Bool | default = true,
          qwen_listen_address | SafeToken | default = "127.0.0.1",
          qwen_port | onix.Port | default = 8000,
          qwen_model_path | AbsolutePath | default = "/home/brittonr/models/1d4bf0f2ff6012fd82039f2fa52739d0dd7c60c0",
          qwen_model_alias | SafeToken | default = "Qwen3.8-27B",
          qwen_max_sequence_length | onix.PositiveInteger | default = 131072,
          qwen_max_generation_tokens | onix.PositiveInteger | default = 8192,
          continuous_slot_scheduler | Bool | default = true,
          continuous_slot_profile | SafeToken | default = "b8",
          prefix_cache | Bool | default = true,
          sampled_fusion | Bool | default = true,
          gdn_decode_step | Bool | default = true,
          qwen_conflicting_units
            | Array SafeToken
            | default
            = [
              "llamacpp-server-vibethinker-britton-desktop.service",
              "docker-tt-inference-server-llama-3-1-8b-instruct-p150.service",
            ],

          # tt-model-owner + lease reconciliation + ttwkv7-owner-control
          tt_model_enable | Bool | default = true,
          lease_reconcile_enable | Bool | default = true,
          lease_reconcile_interval | SafeToken | default = "5min",
          ttwkv7_diagnostic_device | AbsolutePath | default = "/dev/tenstorrent/1",

          # VibeThinker P150x2 benchmark service
          benchmark_enable | Bool | default = true,
          vibethinker_model_path | AbsolutePath | default = "/var/lib/llamacpp-server-vibethinker-britton-desktop/models/VibeThinker-3B.Q8_0.gguf",
          benchmark_inspector_port | onix.Port | default = 50061,

          # CPU Supra-Router-51M inference server
          supra_enable | Bool | default = true,
          supra_port | onix.Port | default = 13306,
          supra_source_model_path | AbsolutePath | default = "/home/brittonr/models/supra-router-51m.gguf",
          supra_ctx_size | onix.PositiveInteger | default = 5120,
          supra_threads | onix.PositiveInteger | default = 4,
          supra_batch_size | onix.PositiveInteger | default = 512,
          supra_parallel_slots | onix.PositiveInteger | default = 1,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let device_mode = if cfg.access_policy == "group-restricted" then "0660" else "0666" in
      let hugepage_mode = if cfg.access_policy == "group-restricted" then "0770" else "0777" in
      let metalium_root = "%{p."tt-metal"}/libexec/tt-metalium" in
      let mesh_descriptor_path = "%{metalium_root}/tt_metal/fabric/mesh_graph_descriptors/%{cfg.mesh_name}_mesh_graph_descriptor.textproto" in
      let slot_policy_file =
        "continuous-slot-policy" ++ (if cfg.continuous_slot_profile == "b8" then "-b8" else "") ++ ".json"
      in

      let hugepages_setup_nu = m%"
        #!%{p.nushell}/bin/nu
        let vendor_id = "1e52"
        let device_pages = [
          { vidpid: "1e52:b140", pages: 4 },
          { vidpid: "1e52:401e", pages: 4 },
          { vidpid: "1e52:faca", pages: 1 },
        ]
        let override_path = "/opt/tenstorrent/bin/hugepages-override.txt"
        let hp_dir_name = "hugepages-1048576kB"

        let total_devs = (^%{p.pciutils}/bin/lspci -d $"($vendor_id):" | lines | where {|l| $l | str trim | is-not-empty } | length)
        if $total_devs == 0 {
          print $"No Tenstorrent devices detected by lspci -d ($vendor_id); skipping hugepages setup"
          exit 0
        }

        let override_per_dev = if ($override_path | path exists) {
          let raw = (open --raw $override_path | str trim)
          let total = ($raw | into int)
          ($total // $total_devs)
        } else {
          0
        }

        mut node_totals = {}
        for spec in $device_pages {
          let pages_each = if $override_per_dev > 0 { $override_per_dev } else { $spec.pages }
          let blocks = (^%{p.pciutils}/bin/lspci -d $spec.vidpid -vmm | split row "\n\n")
          for blk in $blocks {
            if ($blk | str trim | is-empty) {
              continue
            }
            let numa_lines = ($blk | lines | where {|l| $l | str starts-with "NUMANode:" })
            let node = if ($numa_lines | is-empty) {
              "0"
            } else {
              $numa_lines | first | split row "\t" | last | str trim
            }
            let prev = ($node_totals | get -o $node | default 0)
            $node_totals = ($node_totals | upsert $node ($prev + $pages_each))
          }
        }

        for entry in ($node_totals | transpose node needed) {
          let hp_file = $"/sys/devices/system/node/node($entry.node)/hugepages/($hp_dir_name)/nr_hugepages"
          if not ($hp_file | path exists) {
            print -e $"Cannot locate 1GiB hugepages control at ($hp_file)"
            exit 1
          }
          $"($entry.needed)\n" | save -f $hp_file
          let actual = (open --raw $hp_file | str trim | into int)
          if $actual != $entry.needed {
            print -e $"Node ($entry.node): requested ($entry.needed) 1GiB hugepages, got ($actual)"
            exit 1
          }
          print $"Node ($entry.node): configured ($actual) 1GiB hugepages"
        }
      "% in

      let lease_reconcile_nu = m%"
        #!%{p.nushell}/bin/nu
        let runtime_dir = ($env.RUNTIME_DIRECTORY? | default "/run/tt-model-lease-reconcile")
        let cards_file = ($runtime_dir | path join "cards.txt")
        let res = (^%{p."tt-model-owner"}/bin/tt-model-owner cards | complete)
        if $res.exit_code == 0 {
          $res.stdout | save -f $cards_file
        } else {
          "" | save -f $cards_file
        }
        exec %{p."tt-model"}/bin/tt-model reconcile --cards $cards_file --json
      "% in

      let benchmark_orchestrator_nu = m%"
        #!%{p.nushell}/bin/nu
        let qwen_unit = "qwen38-p150x2.service"
        let restore_marker = "/run/tt-vibethinker-benchmark-restore-qwen"
        let success_marker = "/run/tt-vibethinker-benchmark-last-run-succeeded"
        rm -f $success_marker

        if ($restore_marker | path exists) {
          print $"Recovering ($qwen_unit) from interrupted earlier benchmark"
          ^%{p.systemd}/bin/systemctl start $qwen_unit
          rm -f $restore_marker
        }

        let active = (^%{p.systemd}/bin/systemctl is-active --quiet $qwen_unit | complete)
        if $active.exit_code == 0 {
          "" | save -f $restore_marker
          ^%{p.systemd}/bin/systemctl stop $qwen_unit
        }

        try {
          ^%{p."tt-vibethinker-bench"}/bin/tt-vibethinker-bench --llama-bench %{nu_quote "%{p."llama-cpp-metalium"}/bin/llama-bench"} --model %{nu_quote cfg.vibethinker_model_path} --output-root /var/lib/tt-vibethinker-benchmark --cache-root /var/cache/tt-vibethinker-benchmark --logs-root /var/log/tt-vibethinker-benchmark --mesh-descriptor %{nu_quote mesh_descriptor_path} --inspector-port %{std.to_string cfg.benchmark_inspector_port}
          "" | save -f $success_marker
        } catch {|err|
          if ($restore_marker | path exists) {
            ^%{p.systemd}/bin/systemctl start $qwen_unit | complete | ignore
            rm -f $restore_marker
          }
          error make { msg: $err.msg }
        }

        if ($restore_marker | path exists) {
          ^%{p.systemd}/bin/systemctl start $qwen_unit
          rm -f $restore_marker
        }
      "% in

      let supra_prepare_nu = m%"
        #!%{p.nushell}/bin/nu
        let models_dir = "/var/lib/llamacpp-server-supra-router/models"
        let dst = ($models_dir | path join "supra-router-51m.gguf")
        let src = %{nu_quote cfg.supra_source_model_path}
        mkdir $models_dir
        if (not ($dst | path exists)) and ($src | path exists) {
          ^%{p.coreutils}/bin/cp $src $dst
          ^%{p.coreutils}/bin/chmod 0644 $dst
        }
      "% in

      let qwen_exec_args =
        [
          "%{p.qwen38}/bin/qwen38-p150x2-serve",
          "--host",
          cfg.qwen_listen_address,
          "--port",
          std.to_string cfg.qwen_port,
          "--model-path",
          cfg.qwen_model_path,
          "--model-alias",
          cfg.qwen_model_alias,
          "--max-sequence-length",
          std.to_string cfg.qwen_max_sequence_length,
          "--max-generation-tokens",
          std.to_string cfg.qwen_max_generation_tokens,
          "--require-systemd-notify",
        ]
        @ (
          if cfg.continuous_slot_scheduler then
            ["--continuous-slot-policy", "%{p.qwen38}/share/qwen36/%{slot_policy_file}"]
          else
            []
        )
        @ (
          if cfg.prefix_cache then
            ["--prefix-cache-policy", "%{p.qwen38}/share/qwen36/prefix-cache-policy.json"]
          else
            []
        )
      in

      let qwen_unit =
        if cfg.qwen_enable then
          {
            "qwen38-p150x2.service" = {
              sections = {
                Unit = {
                  Description = "Receipt-bound Qwen3.8-27B P150x2 inference service",
                  After = ["network-online.target", "tenstorrent-hugepages.service"],
                  Wants = ["network-online.target", "tenstorrent-hugepages.service"],
                  Conflicts = cfg.qwen_conflicting_units,
                  ConditionPathExists = [
                    cfg.qwen_model_path,
                    "/dev/tenstorrent/0",
                    "/dev/tenstorrent/1",
                  ],
                  StartLimitIntervalSec = "300",
                  StartLimitBurst = "3",
                },
                Service = {
                  Type = "notify",
                  NotifyAccess = "main",
                  User = "root",
                  Group = cfg.device_group,
                  WorkingDirectory = "/var/lib/qwen38-p150x2",
                  StateDirectory = "qwen38-p150x2",
                  StateDirectoryMode = "0750",
                  Environment = [
                    "QWEN36_GDN_DECODE_STEP=%{if cfg.gdn_decode_step then "1" else "0"}",
                    "QWEN36_SAMPLED_FUSION=%{if cfg.sampled_fusion then "1" else "0"}",
                    "QWEN36_MTP_SERVING=0",
                    "TT_CACHE_PATH=%{cfg.qwen_model_path}",
                    "XDG_CACHE_HOME=/var/lib/qwen38-p150x2/cache",
                  ],
                  UnsetEnvironment = [
                    "TT_MESH_GRAPH_DESC_PATH",
                    "TT_METAL_SIMULATOR",
                  ],
                  ExecStart = std.string.join " " qwen_exec_args,
                  LimitCORE = "0",
                  Restart = "on-failure",
                  RestartSec = "15s",
                  TimeoutStartSec = "0",
                  TimeoutStopSec = "120",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let lease_units =
        if cfg.tt_model_enable && cfg.lease_reconcile_enable then
          {
            "tt-model-lease-reconcile.service" = {
              sections = {
                Unit = {
                  Description = "Read-only reconciliation of the tt-model record against card holders",
                },
                Service = {
                  Type = "oneshot",
                  RuntimeDirectory = "tt-model-lease-reconcile",
                  RuntimeDirectoryMode = "0700",
                  Environment = "TT_MODEL_STATE_ROOT=/var/lib/tenstorrent-models",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/tenstorrent/bin/lease-reconcile.nu",
                },
              },
            },
            "tt-model-lease-reconcile.timer" = {
              sections = {
                Unit = {
                  Description = "Periodic read-only tt-model lease reconciliation",
                },
                Timer = {
                  Unit = "tt-model-lease-reconcile.service",
                  OnBootSec = cfg.lease_reconcile_interval,
                  OnUnitActiveSec = cfg.lease_reconcile_interval,
                  Persistent = "false",
                },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in

      let benchmark_unit =
        if cfg.benchmark_enable then
          {
            "tt-vibethinker-benchmark.service" = {
              sections = {
                Unit = {
                  Description = "Validated VibeThinker benchmark matrix for both P150 cards",
                },
                Service = {
                  Type = "oneshot",
                  ExecCondition = "%{p.coreutils}/bin/test -f %{cfg.vibethinker_model_path}",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/tenstorrent/bin/vibethinker-benchmark.nu",
                  User = "root",
                  Group = "root",
                  StateDirectory = "tt-vibethinker-benchmark",
                  StateDirectoryMode = "0755",
                  CacheDirectory = "tt-vibethinker-benchmark",
                  LogsDirectory = "tt-vibethinker-benchmark",
                  WorkingDirectory = "/var/lib/tt-vibethinker-benchmark",
                  TimeoutStartSec = "infinity",
                  Environment = [
                    "HOME=/var/lib/tt-vibethinker-benchmark",
                    "TT_METAL_HOME=%{metalium_root}",
                    "TT_METAL_RUNTIME_ROOT=%{metalium_root}",
                    "TT_MESH_GRAPH_DESC_PATH=%{mesh_descriptor_path}",
                  ],
                },
              },
            },
          }
        else
          {}
      in

      let supra_unit =
        if cfg.supra_enable then
          {
            "llamacpp-server-supra-router.service" = {
              sections = {
                Unit = {
                  Description = "CPU inference server - Supra-Router-51M",
                  After = "network-online.target",
                  Wants = "network-online.target",
                },
                Service = {
                  User = "root",
                  Group = "root",
                  StateDirectory = "llamacpp-server-supra-router",
                  StateDirectoryMode = "0755",
                  WorkingDirectory = "/var/lib/llamacpp-server-supra-router",
                  Environment = "HOME=/var/lib/llamacpp-server-supra-router",
                  UnsetEnvironment = [
                    "GGML_METALIUM_DEVICE_ID",
                    "GGML_METALIUM_MESH_SHAPE",
                    "GGML_METALIUM_TRACE",
                    "TT_MESH_GRAPH_DESC_PATH",
                    "TT_METAL_CACHE",
                    "TT_METAL_INSPECTOR_RPC_SERVER_ADDRESS",
                    "TT_METAL_LOGS_PATH",
                    "TT_VISIBLE_DEVICES",
                  ],
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/tenstorrent/bin/supra-prepare.nu",
                  ExecStart = "%{p."llama-cpp"}/bin/llama-server --host 0.0.0.0 --port %{std.to_string cfg.supra_port} --model /var/lib/llamacpp-server-supra-router/models/supra-router-51m.gguf --alias Supra-Router-51M --ctx-size %{std.to_string cfg.supra_ctx_size} --gpu-layers 0 --load-mode none --metrics --threads %{std.to_string cfg.supra_threads} --threads-batch %{std.to_string cfg.supra_threads} --batch-size %{std.to_string cfg.supra_batch_size} --ubatch-size %{std.to_string cfg.supra_batch_size} --parallel %{std.to_string cfg.supra_parallel_slots} --fit off --temp 0.0",
                  Restart = "on-failure",
                  RestartSec = "10",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let sudoers_rules = m%"
        # Managed by OnixOS (tenstorrent-p150x2): narrow tt-model-owner & ttwkv7-owner-control rules.
        %{cfg.operator_user} ALL=(root) NOPASSWD: %{p."tt-model-owner"}/bin/tt-model-owner
        %{cfg.operator_user} ALL=(root) NOPASSWD: %{p.systemd}/bin/systemctl stop qwen38-p150x2.service
        %{cfg.operator_user} ALL=(root) NOPASSWD: %{p.systemd}/bin/systemctl start qwen38-p150x2.service
        %{cfg.operator_user} ALL=(root) NOPASSWD: %{p.lsof}/bin/lsof %{cfg.ttwkv7_diagnostic_device}
      "% in

      {
        output.host = {
          groups = std.record.from_array [
            { field = cfg.device_group, value = {} },
          ],
          packages = [
            p."llama-cpp",
            p."llama-cpp-metalium",
            p.qwen38,
            p."tt-model",
            p."tt-model-owner",
            p."tt-smi",
            p."tt-vibethinker-bench",
            p."ttwkv7-owner-control",
            p.nushell,
          ],
          kernel = {
            modules = ["tenstorrent"],
          },
          udev_packages = [p."tt-kmd"],
          udev_rules = {
            "99-tenstorrent.rules" = "SUBSYSTEM==\"tenstorrent\", GROUP=\"%{cfg.device_group}\", MODE=\"%{device_mode}\"\n",
          },
          environment = {
            TT_METAL_HOME = metalium_root,
            TT_METAL_RUNTIME_ROOT = metalium_root,
            TT_MESH_GRAPH_DESC_PATH = mesh_descriptor_path,
          },
          tmpfiles =
            if cfg.tt_model_enable then
              [
                "d /var/lib/tenstorrent-models 0755 root root -",
                "d /var/lib/tenstorrent-models/profiles 0755 root root -",
                "L+ /var/lib/tenstorrent-models/owner-helper - - - - %{p."tt-model-owner"}",
              ]
            else
              [],
          files = {
            "tenstorrent/bin/hugepages-setup.nu" = { text = hugepages_setup_nu, mode = "0755" },
            "tenstorrent/bin/lease-reconcile.nu" = { text = lease_reconcile_nu, mode = "0755" },
            "tenstorrent/bin/vibethinker-benchmark.nu" = { text = benchmark_orchestrator_nu, mode = "0755" },
            "tenstorrent/bin/supra-prepare.nu" = { text = supra_prepare_nu, mode = "0755" },
            "sudoers.d/tenstorrent-p150x2" = {
              text = sudoers_rules,
              mode = "0440",
              user = "root",
              group = "root",
            },
          },
          units =
            {
              "dev-hugepages\\x2d1G.mount" = {
                sections = {
                  Unit = {
                    Description = "Mount 1GiB hugepages for Tenstorrent ASICs",
                    DefaultDependencies = "no",
                    Before = "sysinit.target",
                    ConditionCapability = "CAP_SYS_ADMIN",
                    ConditionPathExists = "/sys/kernel/mm/hugepages/hugepages-1048576kB",
                  },
                  Mount = {
                    What = "hugetlbfs",
                    Where = "/dev/hugepages-1G",
                    Type = "hugetlbfs",
                    Options = "pagesize=1G,mode=%{hugepage_mode},nosuid,nodev",
                  },
                },
                wanted_by = ["sysinit.target"],
              },
              "tenstorrent-hugepages.service" = {
                sections = {
                  Unit = {
                    Description = "Configure 1GiB hugepages for Tenstorrent ASICs",
                    DefaultDependencies = "no",
                    Before = "sysinit.target",
                  },
                  Service = {
                    Type = "oneshot",
                    User = "root",
                    ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/tenstorrent/bin/hugepages-setup.nu",
                    Restart = "no",
                    TimeoutStopSec = "10s",
                  },
                },
                wanted_by = ["sysinit.target"],
              },
            }
            & qwen_unit
            & lease_units
            & benchmark_unit
            & supra_unit,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        "llama-cpp" = "/nix/store/00000000000000000000000000000000-llama-cpp",
        "llama-cpp-metalium" = "/nix/store/00000000000000000000000000000000-llama-cpp-metalium",
        lsof = "/nix/store/00000000000000000000000000000000-lsof",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        pciutils = "/nix/store/00000000000000000000000000000000-pciutils",
        qwen38 = "/nix/store/00000000000000000000000000000000-qwen38",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
        "tt-kmd" = "/nix/store/00000000000000000000000000000000-tt-kmd",
        "tt-metal" = "/nix/store/00000000000000000000000000000000-tt-metal",
        "tt-model" = "/nix/store/00000000000000000000000000000000-tt-model",
        "tt-model-owner" = "/nix/store/00000000000000000000000000000000-tt-model-owner",
        "tt-smi" = "/nix/store/00000000000000000000000000000000-tt-smi",
        "tt-vibethinker-bench" = "/nix/store/00000000000000000000000000000000-tt-vibethinker-bench",
        "ttwkv7-owner-control" = "/nix/store/00000000000000000000000000000000-ttwkv7-owner-control",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "tenstorrent-p150x2",
              role_name = 'host,
              instance_name = "tenstorrent-p150x2",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # Driver, udev, hugepages
        std.array.elem "tenstorrent" sample.kernel.modules,
        std.array.elem mock_packages."tt-kmd" sample.udev_packages,
        std.string.contains "MODE=\"0666\"" sample.udev_rules."99-tenstorrent.rules",
        std.record.has_field "dev-hugepages\\x2d1G.mount" sample.units,
        std.record.has_field "tenstorrent-hugepages.service" sample.units,

        # Receipt-bound Qwen3.8-27B + tt-model-owner + benchmark + Supra-Router-51M
        sample.units."qwen38-p150x2.service".sections.Service.Type == "notify",
        sample.units."qwen38-p150x2.service".sections.Service.LimitCORE == "0",
        std.string.contains "--continuous-slot-policy" sample.units."qwen38-p150x2.service".sections.Service.ExecStart,
        std.string.contains "--prefix-cache-policy" sample.units."qwen38-p150x2.service".sections.Service.ExecStart,
        sample.units."tt-model-lease-reconcile.timer".wanted_by == ["timers.target"],
        std.record.has_field "tt-vibethinker-benchmark.service" sample.units,
        std.string.contains "--port 13306" sample.units."llamacpp-server-supra-router.service".sections.Service.ExecStart,
        sample.files."sudoers.d/tenstorrent-p150x2".mode == "0440",

        # Negative contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { access_policy | force = "wide-open" }))
          "access_policy must be",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { qwen_port | force = 13306, supra_port | force = 13306 }))
          "must be distinct",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
