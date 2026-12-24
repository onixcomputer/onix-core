# Declarative OnixOS distributed scheduled Lattice ratchet service.
#
# Runs periodic Lattice workflow sync (`workflows/mantle-*.ncl`), due-trigger
# evaluation (`lattice scheduler-daemon`), trigger/run inspection, optional
# Aspen ratchet telemetry (`octet_vein_aspen_ratchet.nu --json`), and atomic
# BLAKE3-digested receipt emission (`mantle.ratchet-scheduler-receipt.v1`) with
# bounded retention (latest 50 receipts).
#
# Designed for active-primary (`aspen2`, 15s jitter) + staggered-failover
# (`aspen3`, 180s jitter) scheduling with zero Nix binaries, zero Python, and
# zero Bash/POSIX shell scripts.
fun onix =>
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let ca_contracts = import "../lib/ca-store-contracts.ncl" in
  let is_valid_unix_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_valid_host_role = fun v =>
    std.is_string v && (v == "primary" || v == "failover")
  in
  let is_valid_systemd_duration = fun v =>
    std.is_string v
    && std.string.is_match "^[1-9][0-9]*(us|usec|ms|msec|s|sec|second|seconds|m|min|minute|minutes|h|hr|hour|hours|d|day|days|w|week|weeks)$" v
  in
  let is_valid_persistent_state_dir = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
    && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
    && !(v == "/run" || std.string.is_match "^/run/" v)
  in
  let is_outside_nix_store = fun v =>
    disk_headroom.is_safe_absolute_path v
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
  in
  let is_valid_optional_kiln_url = fun v =>
    std.is_string v
    && (
      v == ""
      || std.string.is_match "^https?://[A-Za-z0-9.:-]+(/[A-Za-z0-9._/-]*)?$" v
    )
  in
  let HostRole =
    std.contract.custom (fun label value =>
      if is_valid_host_role value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid host_role '%{std.to_string value}': must be 'primary' or 'failover'"
        |> std.contract.blame
    )
  in
  let SystemdDuration =
    std.contract.custom (fun label value =>
      if is_valid_systemd_duration value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid systemd duration '%{std.to_string value}': expected positive duration like 15min, 2min, 15s, or 180s"
        |> std.contract.blame
    )
  in
  let PersistentStateDir =
    std.contract.custom (fun label value =>
      if is_valid_persistent_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_dir '%{std.to_string value}': must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run"
        |> std.contract.blame
    )
  in
  let NonStorePath =
    std.contract.custom (fun label value =>
      if is_outside_nix_store value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid path '%{std.to_string value}': must be a safe absolute path outside /nix/store without '..' or control characters"
        |> std.contract.blame
    )
  in
  let OptionalKilnUrl =
    std.contract.custom (fun label value =>
      if is_valid_optional_kiln_url value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid kiln_url '%{std.to_string value}': must be empty or a single-line http(s):// URL without whitespace or control characters"
        |> std.contract.blame
    )
  in
  let _validate_settings_impl = fun cfg =>
    if !(is_valid_unix_name cfg.user) then
      'Error { message = "mantle-ratchet-scheduler: user must be a valid Unix account name" }
    else if !(is_valid_unix_name cfg.group) then
      'Error { message = "mantle-ratchet-scheduler: group must be a valid Unix group name" }
    else if !(is_valid_host_role cfg.host_role) then
      'Error { message = "mantle-ratchet-scheduler: host_role must be strictly 'primary' or 'failover'" }
    else if !(is_valid_persistent_state_dir cfg.state_dir) then
      'Error { message = "mantle-ratchet-scheduler: state_dir must be a safe persistent absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if !(is_valid_systemd_duration cfg.schedule_interval) then
      'Error { message = "mantle-ratchet-scheduler: schedule_interval must be a valid positive systemd duration (e.g. 15min)" }
    else if !(is_valid_systemd_duration cfg.randomized_delay_sec) then
      'Error { message = "mantle-ratchet-scheduler: randomized_delay_sec must be a valid positive systemd duration (e.g. 15s, 180s)" }
    else if !(is_valid_systemd_duration cfg.on_boot_sec) then
      'Error { message = "mantle-ratchet-scheduler: on_boot_sec must be a valid positive systemd duration (e.g. 2min)" }
    else if !(disk_headroom.is_safe_absolute_path cfg.peers_file) then
      'Error { message = "mantle-ratchet-scheduler: peers_file must be a safe absolute path without '..' or control characters" }
    else if !(is_valid_optional_kiln_url cfg.kiln_url) then
      'Error { message = "mantle-ratchet-scheduler: kiln_url must be empty or a valid single-line http(s):// URL" }
    else if !(is_outside_nix_store cfg.publish_cas_dir) then
      'Error { message = "mantle-ratchet-scheduler: publish_cas_dir must be a safe absolute path outside /nix/store" }
    else if !(is_outside_nix_store cfg.git_root) then
      'Error { message = "mantle-ratchet-scheduler: git_root must be a safe absolute path outside /nix/store" }
    else if !(is_outside_nix_store cfg.lattice_bin) then
      'Error { message = "mantle-ratchet-scheduler: lattice_bin must be a safe absolute path outside /nix/store" }
    else if !(std.is_array cfg.ca_tree_roots) || std.array.length cfg.ca_tree_roots == 0 || !(std.array.all ca_contracts.is_valid_root_name cfg.ca_tree_roots) then
      'Error { message = "mantle-ratchet-scheduler: ca_tree_roots must be a non-empty array of valid CA root names" }
    else if !(ca_contracts.is_safe_ucan_path cfg.ucan_token_file) then
      'Error { message = "mantle-ratchet-scheduler: ucan_token_file must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'" }
    else if !(disk_headroom.is_positive_int cfg.timeout_start_sec) || cfg.timeout_start_sec > 86400 then
      'Error { message = "mantle-ratchet-scheduler: timeout_start_sec must be a positive integer in 1..=86400" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/mantle-ratchet-scheduler",
        description = "Declarative OnixOS distributed scheduled Lattice ratchet service with operator-owned Lattice config, workflow auto-import, staggered primary/failover timer, and atomic BLAKE3-digested receipts.",
        categories = ["onixos", "lattice", "mantle", "scheduler"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd oneshot service, staggered timer, tmpfiles, Lattice Nickel config, and pure-Nushell tick runner.",
          },
        ],
      },
      packages = [
        "mantle-bin",
        "nushell",
      ],
      roles.host =
        {
          user
            | doc "Unix account executing the Lattice ratchet scheduler tick."
            | onix.UnixName
            | default
            = "brittonr",
          group
            | doc "Primary Unix group owning state_dir and receipts."
            | onix.UnixName
            | default
            = "brittonr",
          state_dir
            | doc "Persistent state directory holding lattice-data/ and receipts/ (must live outside /nix/store, /tmp, /var/tmp, /run)."
            | PersistentStateDir
            | default
            = "/var/lib/mantle-ratchet",
          host_role
            | doc "Scheduler fleet role: strictly 'primary' or 'failover'."
            | HostRole
            | default
            = "primary",
          schedule_interval
            | doc "Systemd OnUnitActiveSec duration between scheduler ticks."
            | SystemdDuration
            | default
            = "15min",
          randomized_delay_sec
            | doc "Systemd RandomizedDelaySec jitter (e.g. 15s for primary, 180s for staggered failover)."
            | SystemdDuration
            | default
            = "15s",
          on_boot_sec
            | doc "Systemd OnBootSec delay before the first scheduler tick after boot."
            | SystemdDuration
            | default
            = "2min",
          peers_file
            | doc "Path to the declarative Mantle CAS peers manifest."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/etc/kiln/mantle-cas-peers.json",
          kiln_url
            | doc "Optional Kiln claim-fencing coordinator URL (falls back cleanly when unreachable or empty)."
            | OptionalKilnUrl
            | default
            = "http://192.168.1.252:9435",
          publish_cas_dir
            | doc "Writable Mantle CAS directory for ratchet artifact publication."
            | NonStorePath
            | default
            = "/var/lib/kiln-mantle/cas",
          git_root
            | doc "Root checkout directory containing OnixResearch/kiln workflows and ratchet scripts."
            | NonStorePath
            | default
            = "/home/brittonr/git",
          lattice_bin
            | doc "Absolute non-store path to the lattice executable (resolved via PATH fallback on hosts without lattice pre-installed)."
            | NonStorePath
            | default
            = "/run/current-system/sw/bin/lattice",
          ca_tree_roots
            | doc "Ordered CA tree root names resolved from Aspen CAS via 'mantle root get' + 'mantle tree materialize' before git_root fallback."
            | Array onix.NonEmptyString
            | default
            = ["tree-main-kiln", "tree-main-onix-core"],
          ucan_token_file
            | doc "Runtime path to the attenuated Ed25519 UCAN bearer token file exported as MANTLE_CAS_UCAN_TOKEN_FILE."
            | ca_contracts.SafeUcanPath
            | default
            = "/run/mantle-ca/cas-put.ucan",
          timeout_start_sec
            | doc "Bounded systemd TimeoutStartSec in seconds (1..=86400)."
            | onix.PositiveInteger
            | default
            = 600,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let _validated =
        _validate_settings_impl cfg
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let host_name = args.machine_name in
      let lattice_data_dir = "%{cfg.state_dir}/lattice-data" in
      let receipts_dir = "%{cfg.state_dir}/receipts" in
      let lattice_config_path = "/etc/mantle-ratchet/lattice-config.ncl" in
      let tick_script_path = "/etc/mantle-ratchet/run-scheduler-tick.nu" in
      let lattice_bin_path = cfg.lattice_bin in
      let nu_bin_path = "%{p.nushell}/bin/nu" in
      let timeout_str = std.to_string cfg.timeout_start_sec in
      let user_cache_dir = "/home/%{cfg.user}/.cache" in
      let ca_tree_roots_json = std.serialize 'Json cfg.ca_tree_roots in
      let ca_tree_roots_csv = std.string.join "," cfg.ca_tree_roots in
      let lattice_config_ncl =
        m%"
          # Operator-owned Lattice configuration managed by onix-core/mantle-ratchet-scheduler.
          let PositiveNumber = std.contract.from_predicate (fun value =>
            std.is_number value && value > 0
          ) in
          let PositiveNatural = std.contract.from_predicate (fun value =>
            std.is_number value && value > 0 && value % 1 == 0
          ) in
          let ProcessLimits = {
            stdin_max_bytes | PositiveNumber,
            stdout_max_bytes | PositiveNumber,
            stderr_max_bytes | PositiveNumber,
            command_agent_timeout_secs | PositiveNumber,
            poll_interval_millis | PositiveNumber,
            teardown_grace_millis | PositiveNumber,
          } in
          let ConcurrencyPolicy = {
            total_slots | PositiveNatural,
            resource_lanes = {
              pure | PositiveNatural,
              process | PositiveNatural,
              network | PositiveNatural,
              filesystem | PositiveNatural,
              image | PositiveNatural,
              agent | PositiveNatural,
              operation | PositiveNatural,
              subworkflow | PositiveNatural,
              approval | PositiveNatural,
            },
          } in
          let stream_limit_bytes = 64 * 1024 * 1024 in
          let default_frontier_slots = 4 in
          let concurrency = {
            total_slots = default_frontier_slots,
            resource_lanes = {
              pure = default_frontier_slots,
              process = default_frontier_slots,
              network = default_frontier_slots,
              filesystem = default_frontier_slots,
              image = default_frontier_slots,
              agent = default_frontier_slots,
              operation = default_frontier_slots,
              subworkflow = default_frontier_slots,
              approval = default_frontier_slots,
            },
          } | ConcurrencyPolicy in
          let configured_process_limits = {
            stdin_max_bytes = stream_limit_bytes,
            stdout_max_bytes = stream_limit_bytes,
            stderr_max_bytes = stream_limit_bytes,
            command_agent_timeout_secs = %{timeout_str},
            poll_interval_millis = 10,
            teardown_grace_millis = 1000,
          } | ProcessLimits in
          {
            data_dir = %{disk_headroom.nu_quote lattice_data_dir},
            default_timeout_secs = %{timeout_str},
            shell = "/run/current-system/sw/bin/sh",
            # Keep ambient effects disabled by default unless an operator profile is attached.
            effect_authority = null,
            max_parallelism = concurrency.total_slots,
            resource_lanes = concurrency.resource_lanes,
            process_limits = configured_process_limits,
            agent_runtime = {
              max_output_bytes = 64 * 1024 * 1024,
              runtimes = {},
              openai_compatible = {},
            },
          }
        "%
      in
      let run_scheduler_tick_nu =
        m%%"
          #!/run/current-system/sw/bin/nu
          # Pure-Nushell distributed Lattice ratchet scheduler tick runner.
          # Managed by OnixOS module onix-core/mantle-ratchet-scheduler.

          def compute-receipt-digest [payload: string]: nothing -> record {
            let b3_bin = (which b3sum | get -o 0.path | default "")
            if ($b3_bin | is-not-empty) {
              let b3_res = ($payload | ^$b3_bin --no-names | complete)
              if $b3_res.exit_code == 0 {
                let hex = ($b3_res.stdout | str trim)
                if ($hex | str length) == 64 {
                  return {
                    algorithm: "blake3"
                    blake3: $hex
                    digest: $"blake3:($hex)"
                  }
                }
              }
            }
            let sha_hex = ($payload | hash sha256)
            {
              algorithm: "sha256"
              blake3: null
              digest: $"sha256:($sha_hex)"
            }
          }

          def write-atomic-json [dest: string, content: string]: nothing -> nothing {
            let dir = ($dest | path dirname)
            let base = ($dest | path basename)
            let tmp = ($dir | path join $".($base).(random uuid).tmp")
            $content | save -f $tmp
            mv -f $tmp $dest
          }

          def normalize-hex64 [v: any]: nothing -> any {
            if $v == null {
              return null
            }
            let raw = ($v | into string | str trim)
            let stripped = ($raw | str replace -r '^(tree://|blake3:|b3:)' '')
            if (($stripped | str length) == 64) and ($stripped =~ '^[0-9a-f]{64}$') {
              $stripped
            } else {
              null
            }
          }

          def resolve-ca-tree-root [
            mantle_bin: string
            root_name: string
            cas_url: string
            peers_file: string
            trees_dir: string
          ]: nothing -> record {
            let get_res = (^$mantle_bin root get --name $root_name --cas-url $cas_url --json | complete)
            let get_parsed = if $get_res.exit_code == 0 {
              try { $get_res.stdout | from json } catch { null }
            } else {
              null
            }
            let root_hex = if $get_parsed != null {
              normalize-hex64 ($get_parsed | get -o root_blake3 | default ($get_parsed | get -o root | default ($get_parsed | get -o digest | default null)))
            } else {
              null
            }
            if $root_hex == null {
              return {
                root_name: $root_name
                resolved: false
                root_blake3: null
                tree_uri: null
                materialized_dir: null
                stderr: ($get_res.stderr | str trim)
              }
            }
            let tree_uri = $"tree://($root_hex)"
            let dest_dir = ($trees_dir | path join $root_hex)
            mkdir $trees_dir
            if ($dest_dir | path exists) and ((try { $dest_dir | path type } catch { "" }) == "dir") {
              return {
                root_name: $root_name
                resolved: true
                root_blake3: $root_hex
                tree_uri: $tree_uri
                materialized_dir: $dest_dir
                cached: true
                stderr: ""
              }
            }
            mut mat_args = ["tree" "materialize" $tree_uri $dest_dir "--cas-url" $cas_url "--json"]
            if ($peers_file | path exists) {
              $mat_args = ($mat_args | append ["--peers-file" $peers_file])
            }
            let mat_res = (^$mantle_bin ...$mat_args | complete)
            {
              root_name: $root_name
              resolved: (($mat_res.exit_code == 0) and ($dest_dir | path exists))
              root_blake3: $root_hex
              tree_uri: $tree_uri
              materialized_dir: (if ($mat_res.exit_code == 0) and ($dest_dir | path exists) { $dest_dir } else { null })
              cached: false
              stderr: ($mat_res.stderr | str trim)
            }
          }

          def main []: nothing -> nothing {
            let t0 = (date now)
            let state_dir = ($env.MANTLE_RATCHET_STATE_DIR? | default %%{disk_headroom.nu_quote cfg.state_dir})
            let lattice_data_dir = ($state_dir | path join "lattice-data")
            let receipts_dir = ($state_dir | path join "receipts")
            let lattice_config = ($env.MANTLE_RATCHET_LATTICE_CONFIG? | default %%{disk_headroom.nu_quote lattice_config_path})
            let lattice_bin_cfg = ($env.MANTLE_RATCHET_LATTICE_BIN? | default %%{disk_headroom.nu_quote lattice_bin_path})
            let lattice_bin = if ($lattice_bin_cfg | path exists) {
              $lattice_bin_cfg
            } else {
              which lattice | get -o 0.path | default ""
            }
            let lattice_available = (($lattice_bin | str trim | is-not-empty) and ($lattice_bin | path exists))
            let nu_bin = ($env.MANTLE_RATCHET_NU_BIN? | default %%{disk_headroom.nu_quote nu_bin_path})
            let host_name = ($env.MANTLE_RATCHET_HOST_NAME? | default %%{disk_headroom.nu_quote host_name})
            let host_role = ($env.MANTLE_RATCHET_HOST_ROLE? | default %%{disk_headroom.nu_quote cfg.host_role})
            let git_root = ($env.ONIX_GIT_ROOT? | default %%{disk_headroom.nu_quote cfg.git_root})
            let peers_file = ($env.MANTLE_CAS_PEERS? | default %%{disk_headroom.nu_quote cfg.peers_file})
            let kiln_url = ($env.MANTLE_RATCHET_KILN_URL? | default %%{disk_headroom.nu_quote cfg.kiln_url})
            let publish_cas_dir = ($env.MANTLE_RATCHET_PUBLISH_CAS_DIR? | default %%{disk_headroom.nu_quote cfg.publish_cas_dir})
            let ucan_token_file = ($env.MANTLE_CAS_UCAN_TOKEN_FILE? | default %%{disk_headroom.nu_quote cfg.ucan_token_file})
            $env.MANTLE_CAS_UCAN_TOKEN_FILE = $ucan_token_file
            let ca_tree_roots_raw = ($env.MANTLE_RATCHET_CA_TREE_ROOTS_JSON? | default %%{disk_headroom.nu_quote ca_tree_roots_json})
            let ca_tree_roots = (try { $ca_tree_roots_raw | from json } catch { ["tree-main-kiln", "tree-main-onix-core"] })
            let trees_dir = ($env.MANTLE_RATCHET_TREES_DIR? | default "/var/lib/kiln-mantle/trees")
            let ca_cas_url = ($env.MANTLE_RATCHET_CAS_URL? | default "http://127.0.0.1:7780")
            let mantle_bin_cfg = ($env.MANTLE_RATCHET_MANTLE_BIN? | default "/run/current-system/sw/bin/mantle")
            let mantle_bin = if ($mantle_bin_cfg | path exists) {
              $mantle_bin_cfg
            } else {
              which mantle | get -o 0.path | default $mantle_bin_cfg
            }
            let mantle_bin_present = if ($mantle_bin | str trim | is-empty) {
              false
            } else if ($mantle_bin | str starts-with "/") {
              $mantle_bin | path exists
            } else {
              which $mantle_bin | is-not-empty
            }

            # 1. Ensure durable Lattice data and receipt directories exist.
            mkdir $lattice_data_dir
            mkdir $receipts_dir

            # 1a. Resolve CA tree roots from Aspen CAS FIRST (tree-main-kiln, tree-main-onix-core),
            #     falling back to git_root only if tree-main-kiln is not yet published.
            let ca_cas_health_url = $"($ca_cas_url | str trim --right --char '/')/v1/cas/health"
            let ca_cas_healthy = (try {
              let _ = (http get --max-time 3sec $ca_cas_health_url)
              true
            } catch {
              false
            })
            let mantle_tree_supported = if $mantle_bin_present {
              let p_root = (try { ^$mantle_bin root get --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
              let p_tree = (try { ^$mantle_bin tree materialize --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
              ($p_root.exit_code == 0) and ($p_tree.exit_code == 0)
            } else {
              false
            }
            mut resolved_ca_trees = {}
            if $ca_cas_healthy and $mantle_tree_supported {
              for rname in $ca_tree_roots {
                let rn = ($rname | into string)
                let res = (resolve-ca-tree-root $mantle_bin $rn $ca_cas_url $peers_file $trees_dir)
                $resolved_ca_trees = ($resolved_ca_trees | upsert $rn $res)
              }
            }
            let kiln_tree_res = ($resolved_ca_trees | get -o "tree-main-kiln" | default null)
            let kiln_ca_dir = if ($kiln_tree_res != null) and ($kiln_tree_res.resolved == true) and ($kiln_tree_res.materialized_dir != null) {
              $kiln_tree_res.materialized_dir
            } else {
              null
            }
            let use_ca_tree = (($kiln_ca_dir != null) and ((($kiln_ca_dir | path join "workflows") | path exists)))
            let source_mode = if $use_ca_tree { "ca-tree" } else { "git-fallback" }
            let kiln_tree_uri = if $use_ca_tree { $kiln_tree_res.tree_uri } else { null }
            let kiln_source_dir = if $use_ca_tree { $kiln_ca_dir } else { ($git_root | path join "OnixResearch/kiln") }

            # 1b. Optional Kiln claim-fencing coordinator health probe (fail-open to local tick).
            let kiln_probe = if ($kiln_url | str trim | is-empty) {
              { configured: false, reachable: false, mode: "local-uncoordinated" }
            } else {
              let probe_url = $"($kiln_url | str trim --right --char '/')/healthz"
              let ok = (try {
                let _ = (http get --max-time 3sec $probe_url)
                true
              } catch {
                false
              })
              {
                configured: true
                reachable: $ok
                mode: (if $ok { "kiln-fenced" } else { "fallback-local" })
              }
            }

            # 2. Import any present workflows/mantle-*.ncl into the host Lattice store.
            let workflows_dir = ($kiln_source_dir | path join "workflows")
            mut imported_workflows = []
            if $lattice_available and ($workflows_dir | path exists) and (($workflows_dir | path type) == "dir") {
              let wf_files = (try { glob $"($workflows_dir)/mantle-*.ncl" | sort } catch { [] })
              for wf in $wf_files {
                let imp = (^$lattice_bin -c $lattice_config import $wf | complete)
                $imported_workflows = ($imported_workflows | append {
                  workflow: ($wf | path basename)
                  path: $wf
                  exit_code: $imp.exit_code
                  ok: ($imp.exit_code == 0)
                  stderr: ($imp.stderr | str trim)
                })
              }
            }

            # 3. Evaluate and execute all due scheduled Lattice triggers (gracefully skipping if lattice is not installed on failover host).
            let sched_res = if $lattice_available {
              ^$lattice_bin -c $lattice_config scheduler-daemon | complete
            } else {
              { exit_code: 0, stdout: "", stderr: "lattice binary not installed on host; skipped scheduler-daemon" }
            }

            # 4. Collect trigger list, persisted runs summary, and optional Aspen ratchet telemetry.
            let triggers_res = if $lattice_available {
              ^$lattice_bin -c $lattice_config triggers list | complete
            } else {
              { exit_code: 0, stdout: "", stderr: "" }
            }
            let runs_res = if $lattice_available {
              ^$lattice_bin -c $lattice_config runs list --output json | complete
            } else {
              { exit_code: 0, stdout: "[]", stderr: "" }
            }
            let runs_parsed = if $runs_res.exit_code == 0 {
              try { $runs_res.stdout | from json } catch { [] }
            } else {
              []
            }

            let ratchet_script = ($kiln_source_dir | path join "scripts/octet_vein_aspen_ratchet.nu")
            let ratchet_probe = if ($ratchet_script | path exists) and (($ratchet_script | path type) == "file") {
              let r_res = (^$nu_bin --no-config-file $ratchet_script --json | complete)
              let r_json = (try { $r_res.stdout | from json } catch { null })
              {
                present: true
                script: $ratchet_script
                exit_code: $r_res.exit_code
                ok: ($r_res.exit_code == 0)
                report: $r_json
                stderr: ($r_res.stderr | str trim)
              }
            } else {
              {
                present: false
                script: $ratchet_script
                exit_code: null
                ok: true
                report: null
                stderr: ""
              }
            }

            # 5. Assemble atomic BLAKE3-digested JSON receipt and prune >50 old receipts.
            let finished = (date now)
            let epoch_secs = ($finished | format date "%s" | into int)
            let timestamp_utc = ($finished | format date "%Y-%m-%dT%H:%M:%SZ")
            let elapsed_ms = ((($finished - $t0) / 1ms) | math round --precision 2)
            let tick_ok = ($sched_res.exit_code == 0)

            let receipt_body = {
              schema: "mantle.ratchet-scheduler-receipt.v1"
              host: $host_name
              host_role: $host_role
              timestamp_utc: $timestamp_utc
              epoch_secs: $epoch_secs
              elapsed_ms: $elapsed_ms
              state_dir: $state_dir
              lattice_config: $lattice_config
              peers_file: $peers_file
              publish_cas_dir: $publish_cas_dir
              kiln_url: $kiln_url
              kiln_fencing: $kiln_probe
              source_mode: $source_mode
              kiln_tree_uri: $kiln_tree_uri
              ca_tree_roots: $ca_tree_roots
              resolved_ca_trees: $resolved_ca_trees
              ucan_token_file: $ucan_token_file
              workflows_dir: $workflows_dir
              workflows_imported_count: ($imported_workflows | length)
              workflows_imported: $imported_workflows
              scheduler_daemon: {
                exit_code: $sched_res.exit_code
                ok: $tick_ok
                stdout: ($sched_res.stdout | str trim)
                stderr: ($sched_res.stderr | str trim)
              }
              triggers: {
                exit_code: $triggers_res.exit_code
                output: ($triggers_res.stdout | str trim)
              }
              runs: {
                exit_code: $runs_res.exit_code
                count: ($runs_parsed | length)
                recent: ($runs_parsed | first 20)
              }
              aspen_ratchet: $ratchet_probe
              ok: $tick_ok
            }

            let canonical_body = ($receipt_body | to json --raw)
            let digest_info = (compute-receipt-digest $canonical_body)
            let receipt_doc = ($receipt_body | merge {
              receipt_digest_algorithm: $digest_info.algorithm
              receipt_blake3: $digest_info.blake3
              receipt_digest: $digest_info.digest
            })
            let receipt_json = (($receipt_doc | to json --indent 2) + "\n")

            let latest_path = ($receipts_dir | path join "latest.json")
            let archived_path = ($receipts_dir | path join $"($epoch_secs).json")
            write-atomic-json $latest_path $receipt_json
            write-atomic-json $archived_path $receipt_json

            # 5b. Publish atomic scheduler receipt into the distributed CA Merkle receipt chain when supported and CAS is healthy.
            let ca_chain_file = ($env.MANTLE_RATCHET_CA_CHAIN_FILE? | default "/var/lib/kiln-mantle/receipts/chain.json")
            let mantle_receipt_supported = if $mantle_bin_present {
              let probe = (try { ^$mantle_bin receipt append --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
              $probe.exit_code == 0
            } else {
              false
            }
            let ca_receipt_pub = if $mantle_receipt_supported and $ca_cas_healthy {
              let chain_parent = ($ca_chain_file | path dirname)
              try { mkdir $chain_parent } catch { null }
              let app_res = (^$mantle_bin receipt append --kind ratchet --host $host_name --payload-file $latest_path --chain-file $ca_chain_file --cas-url $ca_cas_url --json | complete)
              let app_json = if $app_res.exit_code == 0 {
                try { $app_res.stdout | from json } catch { null }
              } else {
                null
              }
              let ca_digest = if $app_json != null {
                $app_json | get -o node_digest | default ($app_json | get -o head_digest | default ($app_json | get -o digest | default null))
              } else {
                null
              }
              {
                available: true
                cas_healthy: true
                published: ($app_res.exit_code == 0)
                exit_code: $app_res.exit_code
                ca_receipt_digest: $ca_digest
                chain_file: $ca_chain_file
                cas_url: $ca_cas_url
                stderr: ($app_res.stderr | str trim)
              }
            } else {
              {
                available: $mantle_receipt_supported
                cas_healthy: $ca_cas_healthy
                published: false
                exit_code: null
                ca_receipt_digest: null
                chain_file: $ca_chain_file
                cas_url: $ca_cas_url
                stderr: (if not $mantle_receipt_supported { "mantle receipt subcommand unavailable" } else { "local Aspen CAS unhealthy" })
              }
            }

            let status_summary = {
              schema: "mantle.ratchet-scheduler-status.v1"
              host: $host_name
              host_role: $host_role
              timestamp_utc: $timestamp_utc
              epoch_secs: $epoch_secs
              elapsed_ms: $elapsed_ms
              ok: $tick_ok
              source_mode: $source_mode
              kiln_tree_uri: $kiln_tree_uri
              receipt_path: $latest_path
              receipt_digest_algorithm: $digest_info.algorithm
              receipt_blake3: $digest_info.blake3
              receipt_digest: $digest_info.digest
              ca_receipt_digest: $ca_receipt_pub.ca_receipt_digest
              ca_receipt_chain: $ca_receipt_pub
            }
            let status_path = ($receipts_dir | path join "status.json")
            write-atomic-json $status_path (($status_summary | to json --indent 2) + "\n")

            # Prune >50 old epoch receipts to keep receipt storage strictly bounded.
            let old_receipts = (
              try { ls $receipts_dir } catch { [] }
              | where { |e| ($e.type == "file") and (($e.name | path basename) =~ '^[0-9]+\.json$') }
              | sort-by -r { |e| ($e.name | path basename | str replace ".json" "" | into int) }
              | skip 50
            )
            for stale in $old_receipts {
              rm -f $stale.name
            }

            if not $tick_ok {
              print -e $"mantle-ratchet-scheduler: lattice scheduler-daemon failed \(exit ($sched_res.exit_code)\): ($sched_res.stderr | str trim)"
              exit $sched_res.exit_code
            }
          }
        "%%
      in
      let rw_paths =
        [
          "-%{cfg.state_dir}",
          "-%{cfg.publish_cas_dir}",
          "-/var/lib/kiln-mantle/receipts",
          "-/var/lib/kiln-mantle/trees",
          "-%{user_cache_dir}",
        ]
      in
      let tmpfiles_list = [
        "d %{cfg.state_dir} 0755 %{cfg.user} %{cfg.group} -",
        "d %{lattice_data_dir} 0755 %{cfg.user} %{cfg.group} -",
        "d %{receipts_dir} 0755 %{cfg.user} %{cfg.group} -",
      ]
      in
      std.seq _validated {
        output.host = {
          packages = [p."mantle-bin", p.nushell],
          tmpfiles = tmpfiles_list,
          files = {
            "mantle-ratchet/lattice-config.ncl" = {
              text = lattice_config_ncl,
              mode = "0644",
            },
            "mantle-ratchet/run-scheduler-tick.nu" = {
              text = run_scheduler_tick_nu,
              mode = "0755",
            },
          },
          units = {
            "mantle-ratchet-scheduler.service" = {
              sections = {
                Unit = {
                  Description = "OnixOS distributed scheduled Lattice ratchet tick (%{cfg.host_role})",
                  After = ["network-online.target"],
                  Wants = ["network-online.target"],
                  ConditionPathExists = "!/etc/initrd-release",
                  StartLimitBurst = "5",
                  StartLimitIntervalSec = "300",
                },
                Service = {
                  Type = "oneshot",
                  User = cfg.user,
                  Group = cfg.group,
                  StateDirectory = "mantle-ratchet",
                  Environment = [
                    "ONIX_GIT_ROOT=%{cfg.git_root}",
                    "MANTLE_CAS_PEERS=%{cfg.peers_file}",
                    "MANTLE_CAS_UCAN_TOKEN_FILE=%{cfg.ucan_token_file}",
                    "MANTLE_RATCHET_CA_TREE_ROOTS=%{ca_tree_roots_csv}",
                    "MANTLE_RATCHET_CA_TREE_ROOTS_JSON=%{ca_tree_roots_json}",
                    "MANTLE_RATCHET_HOST_ROLE=%{cfg.host_role}",
                    "MANTLE_RATCHET_KILN_URL=%{cfg.kiln_url}",
                    "MANTLE_RATCHET_LATTICE_BIN=%{cfg.lattice_bin}",
                    "PATH=/run/current-system/sw/bin:/usr/bin:/bin",
                  ],
                  ExecStart = "%{nu_bin_path} --no-config-file %{tick_script_path}",
                  TimeoutStartSec = timeout_str,
                  PrivateTmp = "true",
                  NoNewPrivileges = "true",
                  ProtectSystem = "strict",
                  ProtectKernelTunables = "true",
                  ProtectKernelModules = "true",
                  ProtectControlGroups = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  ReadWritePaths = rw_paths,
                },
              },
            },
            "mantle-ratchet-scheduler.timer" = {
              sections = {
                Unit = {
                  Description = "Scheduled OnixOS distributed Lattice ratchet timer (%{cfg.host_role})",
                  ConditionPathExists = "!/etc/initrd-release",
                },
                Timer = {
                  OnBootSec = cfg.on_boot_sec,
                  OnUnitActiveSec = cfg.schedule_interval,
                  RandomizedDelaySec = cfg.randomized_delay_sec,
                  Persistent = "true",
                  Unit = "mantle-ratchet-scheduler.service",
                },
              },
              wanted_by = ["timers.target"],
            },
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "mantle-ratchet-scheduler",
              role_name = 'host,
              instance_name = "mantle-ratchet-scheduler",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let primary = run "aspen2" {} in
      let failover =
        run "aspen3" {
          host_role | force = "failover",
          randomized_delay_sec | force = "180s",
          schedule_interval | force = "15min",
          kiln_url | force = "",
        }
      in
      let primary_svc = primary.units."mantle-ratchet-scheduler.service".sections.Service in
      let primary_unit = primary.units."mantle-ratchet-scheduler.service".sections.Unit in
      let primary_timer = primary.units."mantle-ratchet-scheduler.timer".sections.Timer in
      let failover_svc = failover.units."mantle-ratchet-scheduler.service".sections.Service in
      let failover_timer = failover.units."mantle-ratchet-scheduler.timer".sections.Timer in
      let lattice_cfg = primary.files."mantle-ratchet/lattice-config.ncl".text in
      let tick_script = primary.files."mantle-ratchet/run-scheduler-tick.nu".text in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # Defaults strictly JSON-serializable & zero-Nix package list
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        primary.packages == [
          "/nix/store/00000000000000000000000000000000-mantle-bin",
          "/nix/store/00000000000000000000000000000000-nushell",
        ],

        # Emitted Lattice config and pure-Nushell tick runner
        primary.files."mantle-ratchet/lattice-config.ncl".mode == "0644",
        std.string.contains "data_dir = \"/var/lib/mantle-ratchet/lattice-data\"" lattice_cfg,
        std.string.contains "shell = \"/run/current-system/sw/bin/sh\"" lattice_cfg,
        std.string.contains "default_frontier_slots = 4" lattice_cfg,
        std.string.contains "max_parallelism = concurrency.total_slots" lattice_cfg,
        std.string.contains "process_limits = configured_process_limits" lattice_cfg,
        primary.files."mantle-ratchet/run-scheduler-tick.nu".mode == "0755",
        std.string.contains "#!/run/current-system/sw/bin/nu" tick_script,
        std.string.contains "mantle-*.ncl" tick_script,
        std.string.contains "scheduler-daemon" tick_script,
        std.string.contains "triggers list" tick_script,
        std.string.contains "runs list --output json" tick_script,
        std.string.contains "octet_vein_aspen_ratchet.nu" tick_script,
        std.string.contains "mantle.ratchet-scheduler-receipt.v1" tick_script,
        std.string.contains "receipt append --kind ratchet" tick_script,
        std.string.contains "/var/lib/kiln-mantle/receipts/chain.json" tick_script,
        std.string.contains "http://127.0.0.1:7780" tick_script,
        std.string.contains "ca_receipt_digest" tick_script,
        std.string.contains "tree-main-kiln" tick_script,
        std.string.contains "tree-main-onix-core" tick_script,
        std.string.contains "root get --name" tick_script,
        std.string.contains "tree materialize" tick_script,
        std.string.contains "source_mode" tick_script,
        std.string.contains "ca-tree" tick_script,
        std.string.contains "kiln_tree_uri" tick_script,
        std.string.contains "MANTLE_CAS_UCAN_TOKEN_FILE" tick_script,
        std.string.contains "mantle.ratchet-scheduler-status.v1" tick_script,
        std.string.contains "skip 50" tick_script,

        # Primary (aspen2) service & timer wiring
        primary_unit.StartLimitBurst == "5",
        primary_unit.StartLimitIntervalSec == "300",
        primary_svc.Type == "oneshot",
        primary_svc.User == "brittonr",
        primary_svc.Group == "brittonr",
        primary_svc.StateDirectory == "mantle-ratchet",
        primary_svc.TimeoutStartSec == "600",
        primary_svc.PrivateTmp == "true",
        primary_svc.NoNewPrivileges == "true",
        primary_svc.ProtectSystem == "strict",
        primary_svc.ExecStart == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/mantle-ratchet/run-scheduler-tick.nu",
        std.array.elem "ONIX_GIT_ROOT=/home/brittonr/git" primary_svc.Environment,
        std.array.elem "MANTLE_CAS_PEERS=/etc/kiln/mantle-cas-peers.json" primary_svc.Environment,
        std.array.elem "MANTLE_CAS_UCAN_TOKEN_FILE=/run/mantle-ca/cas-put.ucan" primary_svc.Environment,
        std.array.elem "MANTLE_RATCHET_CA_TREE_ROOTS=tree-main-kiln,tree-main-onix-core" primary_svc.Environment,
        std.array.elem "MANTLE_RATCHET_HOST_ROLE=primary" primary_svc.Environment,
        std.array.elem "MANTLE_RATCHET_LATTICE_BIN=/run/current-system/sw/bin/lattice" primary_svc.Environment,
        std.array.elem "PATH=/run/current-system/sw/bin:/usr/bin:/bin" primary_svc.Environment,
        std.array.elem "-/var/lib/mantle-ratchet" primary_svc.ReadWritePaths,
        std.array.elem "-/var/lib/kiln-mantle/cas" primary_svc.ReadWritePaths,
        std.array.elem "-/var/lib/kiln-mantle/receipts" primary_svc.ReadWritePaths,
        std.array.elem "-/var/lib/kiln-mantle/trees" primary_svc.ReadWritePaths,
        std.array.elem "-/home/brittonr/.cache" primary_svc.ReadWritePaths,
        primary_svc.ReadWritePaths |> std.array.all (fun p => std.string.is_match "^-" p),
        primary_timer.OnBootSec == "2min",
        primary_timer.OnUnitActiveSec == "15min",
        primary_timer.RandomizedDelaySec == "15s",
        primary_timer.Persistent == "true",
        primary_timer.Unit == "mantle-ratchet-scheduler.service",
        primary.units."mantle-ratchet-scheduler.timer".wanted_by == ["timers.target"],

        # Failover (aspen3) staggered role wiring
        std.array.elem "MANTLE_RATCHET_HOST_ROLE=failover" failover_svc.Environment,
        failover_timer.OnUnitActiveSec == "15min",
        failover_timer.RandomizedDelaySec == "180s",
        failover.units."mantle-ratchet-scheduler.timer".wanted_by == ["timers.target"],

        # Tmpfiles provisioning
        std.array.elem "d /var/lib/mantle-ratchet 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/mantle-ratchet/lattice-data 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/mantle-ratchet/receipts 0755 brittonr brittonr -" primary.tmpfiles,

        # Positive & fail-closed negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_defaults),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_defaults & { host_role | force = "failover", randomized_delay_sec | force = "180s", kiln_url | force = "" }
          )
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_role | force = "standby" }))
          "host_role must be strictly 'primary' or 'failover'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/nix/store/bad-state" }))
          "state_dir must be a safe persistent absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/tmp/mantle-ratchet" }))
          "state_dir must be a safe persistent absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/var/lib/../etc/ratchet" }))
          "state_dir must be a safe persistent absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/var/lib/ratchet\nExecStart=/bin/sh" }))
          "state_dir must be a safe persistent absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { peers_file | force = "/etc/kiln/../shadow" }))
          "peers_file must be a safe absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { publish_cas_dir | force = "/nix/store/cas" }))
          "publish_cas_dir must be a safe absolute path outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { git_root | force = "relative/git" }))
          "git_root must be a safe absolute path outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lattice_bin | force = "/nix/store/0000-lattice/bin/lattice" }))
          "lattice_bin must be a safe absolute path outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { schedule_interval | force = "15min\nBad=1" }))
          "schedule_interval must be a valid positive systemd duration",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { randomized_delay_sec | force = "bogus" }))
          "randomized_delay_sec must be a valid positive systemd duration",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { kiln_url | force = "ftp://192.168.1.252:9435" }))
          "kiln_url must be empty or a valid single-line http(s):// URL",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { timeout_start_sec | force = 0 }))
          "timeout_start_sec must be a positive integer",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { ca_tree_roots | force = [] }))
          "ca_tree_roots must be a non-empty array",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { ucan_token_file | force = "/run/secrets/cas-put.ucan" }))
          "ucan_token_file",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
