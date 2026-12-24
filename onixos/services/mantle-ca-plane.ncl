# Declarative OnixOS 6-Layer Distributed CA Store Plane convergence module.
#
# Converges all 6 Distributed CA Store layers on `aspen2` (primary, 10s jitter)
# and `aspen3` (failover, 90s jitter) with zero Nix binaries, zero Clan `vars/`,
# zero Python/POSIX shell scripts, and fail-closed Nickel contracts:
#   - Layer 1: Distributed Lazy Store & Unified Host State Overlay (`mantle ca-store`)
#   - Layer 2: Immutable CA `tree://<blake3>` Source Snapshots (`%{state_root}/trees`)
#   - Layer 3: Unified Fleet CA Hyperstore (`mantle hyperstore`, `%{state_root}/hyperstore`)
#   - Layer 4: CA Merkle Receipt Logs (`mantle receipt`, `%{state_root}/receipts`)
#   - Layer 5: Replicated 32-Byte CA Roots (`mantle root`, `%{state_root}/roots`)
#   - Layer 6: Capability-Addressed UCAN Policy + `onix-creds-agent` AF_UNIX socket + Aspen Vault
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let is_valid_unix_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_valid_host_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 128
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]*$" v
  in
  let is_valid_host_role = fun v =>
    std.is_string v && (v == "primary" || v == "failover")
  in
  let is_valid_systemd_duration = fun v =>
    std.is_string v
    && std.string.is_match "^[1-9][0-9]*(us|usec|ms|msec|s|sec|second|seconds|m|min|minute|minutes|h|hr|hour|hours|d|day|days|w|week|weeks)$" v
  in
  let is_valid_state_root = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
    && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
    && !(v == "/run" || std.string.is_match "^/run/" v)
  in
  let is_valid_mantle_store_dir = fun v =>
    disk_headroom.is_safe_absolute_path v
    && std.string.is_match "^/mantle/[^/].*$" v
    && !(std.string.contains ".." v)
    && !(credentials.is_forbidden_secret_path v)
  in
  let is_valid_http_url = fun v =>
    if !(std.is_string v) || !(std.string.is_match "^https?://[A-Za-z0-9._:-]+(/[A-Za-z0-9._/-]*)?$" v) then
      false
    else if std.string.contains ".." v then
      false
    else
      let scheme_len = if std.string.is_match "^https://" v then 8 else 7 in
      let rest = std.string.substring scheme_len (std.string.length v) v in
      let authority = std.array.first (std.string.split "/" rest) in
      let host = std.array.first (std.string.split ":" authority) in
      std.string.length host > 0
      && host != "0.0.0.0"
      && !(std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\\." host)
  in
  let is_valid_peers_file = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
  in
  let is_valid_creds_socket = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && credentials.is_valid_local_secret_path v
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/run/artifacts" || std.string.is_match "^/run/artifacts/" v)
  in
  let is_valid_exec_bin = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(std.string.is_match "(^|/)nix(-store)?$" v)
  in
  let HostName =
    std.contract.custom (fun label value =>
      if is_valid_host_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid host_name '%{std.to_string value}': must be a non-empty hostname without '..' or whitespace"
        |> std.contract.blame
    )
  in
  let HostRole =
    std.contract.custom (fun label value =>
      if is_valid_host_role value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid host_role '%{std.to_string value}': must be strictly 'primary' or 'failover'"
        |> std.contract.blame
    )
  in
  let StateRootPath =
    std.contract.custom (fun label value =>
      if is_valid_state_root value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_root '%{std.to_string value}': must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets without '..'"
        |> std.contract.blame
    )
  in
  let MantleStoreDir =
    std.contract.custom (fun label value =>
      if is_valid_mantle_store_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid mantle_store_dir '%{std.to_string value}': must be a non-empty absolute path starting with '/mantle/' without '..'"
        |> std.contract.blame
    )
  in
  let HttpUrl =
    std.contract.custom (fun label value =>
      if is_valid_http_url value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid HTTP URL '%{std.to_string value}': must be a single-line http(s):// URL (rejecting 0.0.0.0, CGNAT 100.64.0.0/10, '..' and whitespace)"
        |> std.contract.blame
    )
  in
  let PeersFilePath =
    std.contract.custom (fun label value =>
      if is_valid_peers_file value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid peers_file '%{std.to_string value}': must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'"
        |> std.contract.blame
    )
  in
  let CredsSocketPath =
    std.contract.custom (fun label value =>
      if is_valid_creds_socket value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid creds_socket '%{std.to_string value}': must be a safe AF_UNIX socket path outside /run/secrets/, /run/artifacts/, and /nix/store/ without '..'"
        |> std.contract.blame
    )
  in
  let SystemdDuration =
    std.contract.custom (fun label value =>
      if is_valid_systemd_duration value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid systemd duration '%{std.to_string value}': expected positive duration like 5min, 45s, 10s, or 90s"
        |> std.contract.blame
    )
  in
  let ExecBinPath =
    std.contract.custom (fun label value =>
      if is_valid_exec_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid binary path '%{std.to_string value}': must be a safe non-root absolute executable path outside /nix/store and /run/secrets (zero nix binaries)"
        |> std.contract.blame
    )
  in
  let _validate_settings_impl = fun cfg =>
    if !(is_valid_unix_name cfg.user) then
      'Error { message = "mantle-ca-plane: user must be a valid Unix account name" }
    else if !(is_valid_unix_name cfg.group) then
      'Error { message = "mantle-ca-plane: group must be a valid Unix group name" }
    else if !(is_valid_host_name cfg.host_name) then
      'Error { message = "mantle-ca-plane: host_name must be a non-empty hostname without '..' or whitespace" }
    else if !(is_valid_host_role cfg.host_role) then
      'Error { message = "mantle-ca-plane: host_role must be strictly 'primary' or 'failover'" }
    else if !(is_valid_state_root cfg.state_root) then
      'Error { message = "mantle-ca-plane: state_root must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets without '..'" }
    else if !(is_valid_mantle_store_dir cfg.mantle_store_dir) then
      'Error { message = "mantle-ca-plane: mantle_store_dir must be a non-empty absolute path starting with '/mantle/' without '..'" }
    else if !(is_valid_http_url cfg.cas_url) then
      'Error { message = "mantle-ca-plane: cas_url must be a valid single-line http(s):// URL (rejecting 0.0.0.0, CGNAT, and '..')" }
    else if !(is_valid_peers_file cfg.peers_file) then
      'Error { message = "mantle-ca-plane: peers_file must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'" }
    else if !(is_valid_creds_socket cfg.creds_socket) then
      'Error { message = "mantle-ca-plane: creds_socket must be a safe AF_UNIX socket path rejecting /run/secrets/, /run/artifacts/, /nix/store/, and '..'" }
    else if !(is_valid_http_url cfg.aspen_vault_url) then
      'Error { message = "mantle-ca-plane: aspen_vault_url must be a valid single-line http(s):// URL (rejecting 0.0.0.0, CGNAT, and '..')" }
    else if !(is_valid_systemd_duration cfg.sync_interval) then
      'Error { message = "mantle-ca-plane: sync_interval must be a valid positive systemd duration (e.g. 5min)" }
    else if !(is_valid_systemd_duration cfg.randomized_delay_sec) then
      'Error { message = "mantle-ca-plane: randomized_delay_sec must be a valid positive systemd duration (e.g. 10s, 90s)" }
    else if !(is_valid_systemd_duration cfg.on_boot_sec) then
      'Error { message = "mantle-ca-plane: on_boot_sec must be a valid positive systemd duration (e.g. 45s)" }
    else if !(is_valid_exec_bin cfg.mantle_bin) then
      'Error { message = "mantle-ca-plane: mantle_bin must be a safe non-store absolute executable path without '..' or nix binaries" }
    else if !(is_valid_exec_bin cfg.nu_bin) then
      'Error { message = "mantle-ca-plane: nu_bin must be a safe non-store absolute executable path without '..' or nix binaries" }
    else if !(disk_headroom.is_positive_int cfg.timeout_start_sec) || cfg.timeout_start_sec > 3600 then
      'Error { message = "mantle-ca-plane: timeout_start_sec must be a positive integer in 1..=3600" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/mantle-ca-plane",
        description = "Declarative OnixOS 6-Layer Distributed CA Store plane convergence service uniting store overlay, tree cache, hyperstore, Merkle receipt log, replicated 32-byte CA roots, and capability-addressed UCAN / onix-creds-agent policy with zero Nix and zero Clan vars.",
        categories = ["onixos", "mantle", "cas", "security"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS manifests (/etc/mantle-ca/{ca-plane.json,ucan-policy.json}), pure-Nushell convergence runner (/etc/mantle-ca/run-ca-sync.nu), tmpfiles, and hardened mantle-ca-sync.{service,timer}.",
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
            | doc "Unprivileged Unix account owning state_root and running mantle-ca-sync.service."
            | onix.UnixName
            | default
            = "brittonr",
          group
            | doc "Primary Unix group owning state_root."
            | onix.UnixName
            | default
            = "brittonr",
          host_name
            | doc "Non-empty logical hostname participating in the Distributed CA Store plane."
            | HostName
            | default
            = "aspen2",
          host_role
            | doc "Convergence fleet role: strictly 'primary' or 'failover'."
            | HostRole
            | default
            = "primary",
          state_root
            | doc "Persistent root directory uniting state, trees, hyperstore, receipts, and roots (outside /nix/store, /tmp, /var/tmp, /run)."
            | StateRootPath
            | default
            = "/var/lib/kiln-mantle",
          mantle_store_dir
            | doc "Declarative content-addressed Mantle store directory (non-empty absolute path starting with '/mantle/' without '..')."
            | MantleStoreDir
            | default
            = "/mantle/store",
          cas_url
            | doc "Local Aspen CAS loopback HTTP URL (default http://127.0.0.1:7780)."
            | HttpUrl
            | default
            = "http://127.0.0.1:7780",
          peers_file
            | doc "Declarative direct-LAN Iroh CAS peer manifest path."
            | PeersFilePath
            | default
            = "/etc/kiln/mantle-cas-peers.json",
          creds_socket
            | doc "Capability-addressed onix-creds-agent AF_UNIX socket path (rejects /run/secrets/, /run/artifacts/, and /nix/store/)."
            | CredsSocketPath
            | default
            = "/run/onix-creds/socket",
          aspen_vault_url
            | doc "Local Aspen Vault Authority loopback HTTP URL (default http://127.0.0.1:8443 matching aspen-vault.ncl on aspen2/aspen3)."
            | HttpUrl
            | default
            = "http://127.0.0.1:8443",
          sync_interval
            | doc "Systemd OnUnitActiveSec interval between CA-plane convergence ticks."
            | SystemdDuration
            | default
            = "5min",
          randomized_delay_sec
            | doc "Systemd RandomizedDelaySec jitter ('10s' on primary, '90s' on failover)."
            | SystemdDuration
            | default
            = "10s",
          on_boot_sec
            | doc "Systemd OnBootSec delay before the initial CA-plane convergence tick."
            | SystemdDuration
            | default
            = "45s",
          mantle_bin
            | doc "Absolute non-store path to the mantle executable."
            | ExecBinPath
            | default
            = "/run/current-system/sw/bin/mantle",
          nu_bin
            | doc "Absolute non-store path to the Nushell executable."
            | ExecBinPath
            | default
            = "/run/current-system/sw/bin/nu",
          timeout_start_sec
            | doc "Bounded systemd TimeoutStartSec in seconds (1..=3600)."
            | onix.PositiveInteger
            | default
            = 120,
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
      let dir_state = "%{cfg.state_root}/state" in
      let dir_mantle_store_state = "%{cfg.state_root}/mantle-store-state" in
      let dir_trees = "%{cfg.state_root}/trees" in
      let dir_hyperstore = "%{cfg.state_root}/hyperstore" in
      let dir_receipts = "%{cfg.state_root}/receipts" in
      let dir_roots = "%{cfg.state_root}/roots" in
      let sync_script_path = "/etc/mantle-ca/run-ca-sync.nu" in
      let timeout_str = std.to_string cfg.timeout_start_sec in
      let ca_plane_json =
        std.serialize 'Json {
          schema = "mantle.ca-plane-manifest.v1",
          host_name = cfg.host_name,
          host_role = cfg.host_role,
          state_root = cfg.state_root,
          store_prefix = cfg.mantle_store_dir,
          mantle_store_dir = cfg.mantle_store_dir,
          cas_url = cfg.cas_url,
          peers_file = cfg.peers_file,
          aspen_vault_url = cfg.aspen_vault_url,
          sync_interval = cfg.sync_interval,
          randomized_delay_sec = cfg.randomized_delay_sec,
          mantle_bin = cfg.mantle_bin,
          nu_bin = cfg.nu_bin,
          layer1_store_overlay = {
            store_prefix = cfg.mantle_store_dir,
            state_dir = dir_state,
            cas_url = cfg.cas_url,
            peers_file = cfg.peers_file,
          },
          layer2_tree_cache_dir = dir_trees,
          layer3_hyperstore_dir = dir_hyperstore,
          layer4_receipts_dir = dir_receipts,
          layer5_roots_dir = dir_roots,
          layer6_creds_socket = cfg.creds_socket,
          layer6_zero_clan_vars = true,
          ucan_policy_file = "/etc/mantle-ca/ucan-policy.json",
        }
        ++ "\n"
      in
      let ucan_policy_json =
        std.serialize 'Json {
          schema = "mantle.ucan-policy.v1",
          host_name = cfg.host_name,
          host_role = cfg.host_role,
          capabilities = [
            "cas:put",
            "cas:promote",
            "root:set",
            "receipt:append",
          ],
          max_ttl_secs = 3600,
          max_ttl = "3600s",
          require_ed25519 = true,
          forbid_clan_vars = true,
          creds_socket = cfg.creds_socket,
          aspen_vault_url = cfg.aspen_vault_url,
          resource_prefixes = [
            "/v1/cas/objects/",
            "/v1/cas/narinfo/",
            "/v1/cas/eval-cache/",
            "/v1/cas/abi-meta/",
          ],
        }
        ++ "\n"
      in
      let run_ca_sync_nu =
        m%%"
          #!%%{cfg.nu_bin}
          # Pure-Nushell 6-Layer Distributed CA Store Plane convergence runner.
          # Managed by OnixOS module onix-core/mantle-ca-plane.

          def compute-snapshot-digest [payload: string]: nothing -> record {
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

          def probe-subcommand [mantle_bin: string, subcmds: list<string>]: nothing -> bool {
            if ($mantle_bin | str trim | is-empty) {
              return false
            }
            let bin_exists = if ($mantle_bin | str starts-with "/") {
              $mantle_bin | path exists
            } else {
              (which $mantle_bin | is-not-empty)
            }
            if not $bin_exists {
              return false
            }
            let res = (try { ^$mantle_bin ...$subcmds --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
            $res.exit_code == 0
          }

          def is-hex64 [v: any]: nothing -> bool {
            if $v == null {
              return false
            }
            let s = ($v | into string | str trim)
            ($s | str length) == 64 and ($s =~ '^[0-9a-f]{64}$')
          }

          def main []: nothing -> nothing {
            let t0 = (date now)
            let host_name = ($env.MANTLE_CA_HOST_NAME? | default %%{disk_headroom.nu_quote cfg.host_name})
            let host_role = ($env.MANTLE_CA_HOST_ROLE? | default %%{disk_headroom.nu_quote cfg.host_role})
            let state_root = ($env.MANTLE_CA_STATE_ROOT? | default %%{disk_headroom.nu_quote cfg.state_root})
            let mantle_store_dir = ($env.MANTLE_CA_STORE_DIR? | default %%{disk_headroom.nu_quote cfg.mantle_store_dir})
            let cas_url = ($env.MANTLE_CA_CAS_URL? | default %%{disk_headroom.nu_quote cfg.cas_url})
            let peers_file = ($env.MANTLE_CA_PEERS_FILE? | default %%{disk_headroom.nu_quote cfg.peers_file})
            let creds_socket = ($env.MANTLE_CA_CREDS_SOCKET? | default %%{disk_headroom.nu_quote cfg.creds_socket})
            let aspen_vault_url = ($env.MANTLE_CA_ASPEN_VAULT_URL? | default %%{disk_headroom.nu_quote cfg.aspen_vault_url})
            let mantle_bin_cfg = ($env.MANTLE_CA_MANTLE_BIN? | default %%{disk_headroom.nu_quote cfg.mantle_bin})
            let mantle_bin = if ($mantle_bin_cfg | path exists) {
              $mantle_bin_cfg
            } else {
              which mantle | get -o 0.path | default $mantle_bin_cfg
            }

            let state_dir = ($state_root | path join "state")
            let trees_dir = ($state_root | path join "trees")
            let hyperstore_dir = ($state_root | path join "hyperstore")
            let receipts_dir = ($state_root | path join "receipts")
            let roots_dir = ($state_root | path join "roots")

            # 1. Ensure unified 6-layer CA directories and verify local Aspen CAS, Aspen Vault, and onix-creds-agent socket.
            mkdir $state_dir
            mkdir $trees_dir
            mkdir $hyperstore_dir
            mkdir $receipts_dir
            mkdir $roots_dir

            let dirs_ready = (
              ($state_dir | path exists)
              and ($trees_dir | path exists)
              and ($hyperstore_dir | path exists)
              and ($receipts_dir | path exists)
              and ($roots_dir | path exists)
            )

            let cas_health_url = $"($cas_url | str trim --right --char '/')/v1/cas/health"
            let cas_health = (try {
              let body = (http get --max-time 3sec $cas_health_url)
              { healthy: true, url: $cas_health_url, body: $body }
            } catch { |err|
              { healthy: false, url: $cas_health_url, error: ($err.msg? | default "unreachable") }
            })

            let vault_base = ($aspen_vault_url | str trim --right --char '/')
            let vault_health = (try {
              let body = (http get --max-time 3sec $"($vault_base)/v1/health")
              { healthy: true, url: $"($vault_base)/v1/health", body: $body }
            } catch {
              try {
                let body = (http get --max-time 3sec $"($vault_base)/healthz")
                { healthy: true, url: $"($vault_base)/healthz", body: $body }
              } catch { |err|
                { healthy: false, url: $"($vault_base)/v1/health", error: ($err.msg? | default "unreachable") }
              }
            })

            let creds_socket_exists = ($creds_socket | path exists)
            let creds_socket_is_socket = if $creds_socket_exists {
              try { ($creds_socket | path type) == "socket" } catch { false }
            } else {
              false
            }
            let creds_probe = {
              socket_path: $creds_socket
              exists: $creds_socket_exists
              is_socket: $creds_socket_is_socket
              zero_clan_vars: true
            }

            # 2. Layer 1: `mantle ca-store status` (gracefully tolerating transitional mantle binaries).
            let ca_store_available = (probe-subcommand $mantle_bin ["ca-store", "status"])
            let layer1_ca_store = if $ca_store_available {
              let res = (^$mantle_bin ca-store status --state-dir $state_dir --cas-url $cas_url --json | complete)
              let parsed = if $res.exit_code == 0 {
                try { $res.stdout | from json } catch { null }
              } else {
                null
              }
              {
                available: true
                exit_code: $res.exit_code
                ok: ($res.exit_code == 0)
                report: $parsed
                stderr: ($res.stderr | str trim)
              }
            } else {
              {
                available: false
                exit_code: null
                ok: false
                report: null
                stderr: "mantle ca-store subcommand unavailable on current mantle binary"
              }
            }

            # 3. Layer 3: `mantle hyperstore stats` (gracefully tolerating transitional mantle binaries).
            let hyperstore_available = (probe-subcommand $mantle_bin ["hyperstore", "stats"])
            let layer3_hyperstore = if $hyperstore_available {
              let res = (^$mantle_bin hyperstore stats --cas-url $cas_url --json | complete)
              let parsed = if $res.exit_code == 0 {
                try { $res.stdout | from json } catch { null }
              } else {
                null
              }
              {
                available: true
                exit_code: $res.exit_code
                ok: ($res.exit_code == 0)
                report: $parsed
                stderr: ($res.stderr | str trim)
              }
            } else {
              {
                available: false
                exit_code: null
                ok: false
                report: null
                stderr: "mantle hyperstore subcommand unavailable on current mantle binary"
              }
            }

            # 4. Layer 4: Append a `sync` receipt to `%{state_root}/receipts/chain.json`.
            let now_ts = (date now)
            let tick_payload_doc = {
              schema: "mantle.ca-plane-sync-payload.v1"
              host_name: $host_name
              host_role: $host_role
              timestamp_utc: ($now_ts | format date "%Y-%m-%dT%H:%M:%SZ")
              state_root: $state_root
              dirs_ready: $dirs_ready
              cas_healthy: $cas_health.healthy
              aspen_vault_healthy: $vault_health.healthy
              creds_socket_present: $creds_socket_exists
              ca_store_available: $ca_store_available
              ca_store_ok: $layer1_ca_store.ok
              hyperstore_available: $hyperstore_available
              hyperstore_ok: $layer3_hyperstore.ok
            }
            let tick_payload_raw = ($tick_payload_doc | to json --raw)
            let tick_payload_digest = (compute-snapshot-digest $tick_payload_raw)
            let payload_file = ($receipts_dir | path join "sync-payload-latest.json")
            write-atomic-json $payload_file (($tick_payload_doc | to json --indent 2) + "\n")

            let chain_file = ($receipts_dir | path join "chain.json")
            let receipt_available = (probe-subcommand $mantle_bin ["receipt", "append"])
            let layer4_receipt = if $receipt_available and $cas_health.healthy {
              let res = (^$mantle_bin receipt append --kind sync --host $host_name --payload-file $payload_file --chain-file $chain_file --cas-url $cas_url --json | complete)
              let parsed = if $res.exit_code == 0 {
                try { $res.stdout | from json } catch { null }
              } else {
                null
              }
              let head_candidate = if $parsed != null {
                $parsed | get -o node_digest | default ($parsed | get -o head_digest | default ($parsed | get -o digest | default null))
              } else {
                null
              }
              {
                available: true
                attempted: true
                exit_code: $res.exit_code
                ok: ($res.exit_code == 0)
                chain_file: $chain_file
                head_digest: $head_candidate
                report: $parsed
                stderr: ($res.stderr | str trim)
              }
            } else {
              {
                available: $receipt_available
                attempted: false
                exit_code: null
                ok: false
                chain_file: $chain_file
                head_digest: null
                report: null
                stderr: (if not $receipt_available { "mantle receipt subcommand unavailable on current mantle binary" } else { "local Aspen CAS health probe failed; skipped receipt append" })
              }
            }

            # 5. Layer 5: Advance & sync replicated 32-byte `receipt-chain-head` CA root.
            let chain_existing_head = if ($chain_file | path exists) {
              try {
                let c = (open $chain_file)
                $c | get -o head_digest | default ($c | get -o node_digest | default null)
              } catch { null }
            } else {
              null
            }
            let resolved_head = if (is-hex64 $layer4_receipt.head_digest) {
              $layer4_receipt.head_digest
            } else if (is-hex64 $chain_existing_head) {
              $chain_existing_head
            } else if (is-hex64 $tick_payload_digest.blake3) {
              $tick_payload_digest.blake3
            } else {
              null
            }

            let root_available = ((probe-subcommand $mantle_bin ["root", "set"]) and (probe-subcommand $mantle_bin ["root", "sync"]))
            let layer5_roots = if $root_available and $cas_health.healthy and (is-hex64 $resolved_head) {
              let set_res = (^$mantle_bin root set --name receipt-chain-head --root $resolved_head --host $host_name --cas-url $cas_url --json | complete)
              let set_parsed = if $set_res.exit_code == 0 {
                try { $set_res.stdout | from json } catch { null }
              } else {
                null
              }
              let sync_res = if ($peers_file | path exists) {
                ^$mantle_bin root sync --name receipt-chain-head --cas-url $cas_url --peers-file $peers_file --json | complete
              } else {
                ^$mantle_bin root sync --name receipt-chain-head --cas-url $cas_url --json | complete
              }
              let sync_parsed = if $sync_res.exit_code == 0 {
                try { $sync_res.stdout | from json } catch { null }
              } else {
                null
              }
              {
                available: true
                attempted: true
                root_name: "receipt-chain-head"
                root_blake3: $resolved_head
                set_exit_code: $set_res.exit_code
                set_ok: ($set_res.exit_code == 0)
                set_report: $set_parsed
                set_stderr: ($set_res.stderr | str trim)
                sync_exit_code: $sync_res.exit_code
                sync_ok: ($sync_res.exit_code == 0)
                sync_report: $sync_parsed
                sync_stderr: ($sync_res.stderr | str trim)
              }
            } else {
              {
                available: $root_available
                attempted: false
                root_name: "receipt-chain-head"
                root_blake3: $resolved_head
                set_exit_code: null
                set_ok: false
                set_report: null
                set_stderr: (if not $root_available { "mantle root subcommand unavailable on current mantle binary" } else if not $cas_health.healthy { "local Aspen CAS unhealthy" } else { "no 64-hex receipt-chain-head digest available" })
                sync_exit_code: null
                sync_ok: false
                sync_report: null
                sync_stderr: ""
              }
            }

            # 6. Probe declarative `/mantle/store` + manifest status and atomically write `%{state_root}/receipts/ca-plane-status.json` with BLAKE3 digest.
            let mantle_store_present = (
              ($mantle_store_dir | path exists)
              and ((try { $mantle_store_dir | path type } catch { "" }) == "dir")
            )
            let mantle_store_entry_count = if $mantle_store_present {
              try { ls $mantle_store_dir | length } catch { 0 }
            } else {
              0
            }
            let mantle_store_manifest_path = ($state_root | path join "mantle-store-manifest.json")
            let mantle_store_manifest_present = ($mantle_store_manifest_path | path exists)
            let mantle_store_manifest_doc = if $mantle_store_manifest_present {
              try { open --raw $mantle_store_manifest_path | from json } catch { null }
            } else {
              null
            }
            let mantle_store_zero_nix_elf_verified = if $mantle_store_manifest_doc != null {
              ($mantle_store_manifest_doc | get -o zero_nix_elf_verified | default false) == true
            } else {
              false
            }
            let mantle_store_status = {
              dir: $mantle_store_dir
              present: $mantle_store_present
              entry_count: $mantle_store_entry_count
              manifest_present: $mantle_store_manifest_present
              zero_nix_elf_verified: $mantle_store_zero_nix_elf_verified
            }

            let finished = (date now)
            let epoch_secs = ($finished | format date "%s" | into int)
            let timestamp_utc = ($finished | format date "%Y-%m-%dT%H:%M:%SZ")
            let elapsed_ms = ((($finished - $t0) / 1ms) | math round --precision 2)

            let status_body = {
              schema: "mantle.ca-plane-status.v1"
              host_name: $host_name
              host_role: $host_role
              timestamp_utc: $timestamp_utc
              epoch_secs: $epoch_secs
              elapsed_ms: $elapsed_ms
              state_root: $state_root
              cas_url: $cas_url
              peers_file: $peers_file
              aspen_vault_url: $aspen_vault_url
              creds_socket: $creds_socket
              mantle_bin: $mantle_bin
              dirs_ready: $dirs_ready
              directories: {
                state: $state_dir
                trees: $trees_dir
                hyperstore: $hyperstore_dir
                receipts: $receipts_dir
                roots: $roots_dir
              }
              mantle_store: $mantle_store_status
              cas_health: $cas_health
              aspen_vault: $vault_health
              layer1_store_overlay: $layer1_ca_store
              layer2_tree_cache: {
                dir: $trees_dir
                present: ($trees_dir | path exists)
              }
              layer3_hyperstore: $layer3_hyperstore
              layer4_receipts: $layer4_receipt
              layer5_roots: $layer5_roots
              layer6_creds: $creds_probe
              zero_clan_vars: true
            }

            let canonical_status = ($status_body | to json --raw)
            let status_digest = (compute-snapshot-digest $canonical_status)
            let status_doc = ($status_body | merge {
              status_digest_algorithm: $status_digest.algorithm
              status_blake3: $status_digest.blake3
              status_digest: $status_digest.digest
            })
            let status_path = ($receipts_dir | path join "ca-plane-status.json")
            write-atomic-json $status_path (($status_doc | to json --indent 2) + "\n")
          }
        "%%
      in
      let tmpfiles_list = [
        "d %{cfg.mantle_store_dir} 0755 root root -",
        "d %{cfg.state_root} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_mantle_store_state} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_state} 0750 %{cfg.user} %{cfg.group} -",
        "d %{dir_trees} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_hyperstore} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_receipts} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_roots} 0755 %{cfg.user} %{cfg.group} -",
      ]
      in
      std.seq _validated {
        output.host = {
          packages = [p."mantle-bin", p.nushell],
          tmpfiles = tmpfiles_list,
          files = {
            "mantle-ca/ca-plane.json" = {
              text = ca_plane_json,
              mode = "0644",
            },
            "mantle-ca/ucan-policy.json" = {
              text = ucan_policy_json,
              mode = "0644",
            },
            "mantle-ca/run-ca-sync.nu" = {
              text = run_ca_sync_nu,
              mode = "0755",
            },
          },
          units = {
            "mantle-ca-sync.service" = {
              sections = {
                Unit = {
                  Description = "OnixOS 6-layer Distributed CA Store plane convergence tick (%{cfg.host_role})",
                  After = [
                    "network-online.target",
                    "mantle-cas-http.service",
                    "aspen-vault.service",
                    "onix-creds-agent.socket",
                  ],
                  Wants = [
                    "network-online.target",
                    "mantle-cas-http.service",
                    "aspen-vault.service",
                    "onix-creds-agent.socket",
                  ],
                  ConditionPathExists = "!/etc/initrd-release",
                  StartLimitBurst = "5",
                  StartLimitIntervalSec = "300",
                },
                Service = {
                  Type = "oneshot",
                  User = cfg.user,
                  Group = cfg.group,
                  Environment = [
                    "MANTLE_CA_HOST_NAME=%{cfg.host_name}",
                    "MANTLE_CA_HOST_ROLE=%{cfg.host_role}",
                    "MANTLE_CA_STATE_ROOT=%{cfg.state_root}",
                    "MANTLE_CA_STORE_DIR=%{cfg.mantle_store_dir}",
                    "MANTLE_CA_CAS_URL=%{cfg.cas_url}",
                    "MANTLE_CA_PEERS_FILE=%{cfg.peers_file}",
                    "MANTLE_CA_CREDS_SOCKET=%{cfg.creds_socket}",
                    "MANTLE_CA_ASPEN_VAULT_URL=%{cfg.aspen_vault_url}",
                    "MANTLE_CA_MANTLE_BIN=%{cfg.mantle_bin}",
                    "PATH=/run/current-system/sw/bin:/usr/bin:/bin",
                  ],
                  ExecStart = "%{cfg.nu_bin} --no-config-file %{sync_script_path}",
                  TimeoutStartSec = timeout_str,
                  UMask = "0027",
                  PrivateTmp = "true",
                  NoNewPrivileges = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  ProtectKernelTunables = "true",
                  ProtectKernelModules = "true",
                  ProtectControlGroups = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  InaccessiblePaths = ["/run/secrets"],
                  ReadWritePaths = [cfg.state_root],
                },
              },
            },
            "mantle-ca-sync.timer" = {
              sections = {
                Unit = {
                  Description = "OnixOS 6-layer Distributed CA Store plane convergence timer (%{cfg.host_role})",
                  ConditionPathExists = "!/etc/initrd-release",
                },
                Timer = {
                  OnBootSec = cfg.on_boot_sec,
                  OnUnitActiveSec = cfg.sync_interval,
                  RandomizedDelaySec = cfg.randomized_delay_sec,
                  Persistent = "true",
                  Unit = "mantle-ca-sync.service",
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
      let run_raw = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "mantle-ca-plane",
              role_name = 'host,
              instance_name = "mantle-ca-plane",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output
      in
      let primary_out = run_raw "aspen2" { host_name | force = "aspen2", host_role | force = "primary", randomized_delay_sec | force = "10s" } in
      let failover_out =
        run_raw
          "aspen3"
          {
            host_name | force = "aspen3",
            host_role | force = "failover",
            randomized_delay_sec | force = "90s",
          }
      in
      let primary = primary_out.host | onix.host.HostOutput in
      let failover = failover_out.host | onix.host.HostOutput in
      let primary_unit = primary.units."mantle-ca-sync.service".sections.Unit in
      let primary_svc = primary.units."mantle-ca-sync.service".sections.Service in
      let primary_timer = primary.units."mantle-ca-sync.timer".sections.Timer in
      let failover_svc = failover.units."mantle-ca-sync.service".sections.Service in
      let failover_timer = failover.units."mantle-ca-sync.timer".sections.Timer in
      let ca_plane = std.deserialize 'Json primary.files."mantle-ca/ca-plane.json".text in
      let failover_ca_plane = std.deserialize 'Json failover.files."mantle-ca/ca-plane.json".text in
      let ucan_policy = std.deserialize 'Json primary.files."mantle-ca/ucan-policy.json".text in
      let sync_script = primary.files."mantle-ca/run-ca-sync.nu".text in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults, zero-Nix package list, and zero Clan vars
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        primary.packages == [
          "/nix/store/00000000000000000000000000000000-mantle-bin",
          "/nix/store/00000000000000000000000000000000-nushell",
        ],
        credentials.assert_zero_clan_vars primary_out,
        credentials.assert_zero_clan_vars failover_out,

        # Declarative 6-layer CA-plane manifest (/etc/mantle-ca/ca-plane.json)
        primary.files."mantle-ca/ca-plane.json".mode == "0644",
        ca_plane.schema == "mantle.ca-plane-manifest.v1",
        ca_plane.host_name == "aspen2",
        ca_plane.host_role == "primary",
        ca_plane.store_prefix == "/mantle/store",
        ca_plane.mantle_store_dir == "/mantle/store",
        ca_plane.cas_url == "http://127.0.0.1:7780",
        ca_plane.aspen_vault_url == "http://127.0.0.1:8443",
        ca_plane.peers_file == "/etc/kiln/mantle-cas-peers.json",
        ca_plane.layer1_store_overlay.state_dir == "/var/lib/kiln-mantle/state",
        ca_plane.layer1_store_overlay.store_prefix == "/mantle/store",
        ca_plane.layer2_tree_cache_dir == "/var/lib/kiln-mantle/trees",
        ca_plane.layer3_hyperstore_dir == "/var/lib/kiln-mantle/hyperstore",
        ca_plane.layer4_receipts_dir == "/var/lib/kiln-mantle/receipts",
        ca_plane.layer5_roots_dir == "/var/lib/kiln-mantle/roots",
        ca_plane.layer6_creds_socket == "/run/onix-creds/socket",
        ca_plane.layer6_zero_clan_vars == true,
        failover_ca_plane.host_name == "aspen3",
        failover_ca_plane.host_role == "failover",
        failover_ca_plane.randomized_delay_sec == "90s",

        # Declarative UCAN policy (/etc/mantle-ca/ucan-policy.json)
        primary.files."mantle-ca/ucan-policy.json".mode == "0644",
        ucan_policy.schema == "mantle.ucan-policy.v1",
        std.array.elem "cas:put" ucan_policy.capabilities,
        std.array.elem "cas:promote" ucan_policy.capabilities,
        std.array.elem "root:set" ucan_policy.capabilities,
        std.array.elem "receipt:append" ucan_policy.capabilities,
        ucan_policy.max_ttl_secs == 3600,
        ucan_policy.max_ttl == "3600s",
        ucan_policy.require_ed25519 == true,
        ucan_policy.forbid_clan_vars == true,

        # Pure-Nushell convergence runner (/etc/mantle-ca/run-ca-sync.nu)
        primary.files."mantle-ca/run-ca-sync.nu".mode == "0755",
        std.string.contains "#!/run/current-system/sw/bin/nu" sync_script,
        std.string.contains "/v1/cas/health" sync_script,
        std.string.contains "ca-store status" sync_script,
        std.string.contains "hyperstore stats" sync_script,
        std.string.contains "receipt append --kind sync" sync_script,
        std.string.contains "root set --name receipt-chain-head" sync_script,
        std.string.contains "root sync" sync_script,
        std.string.contains "ca-plane-status.json" sync_script,
        std.string.contains "mantle_store" sync_script,
        std.string.contains "mantle-store-manifest.json" sync_script,
        std.string.contains "zero_nix_elf_verified" sync_script,
        std.string.contains "b3sum" sync_script,

        # Hardened systemd service & staggered primary/failover timers
        std.array.elem "mantle-cas-http.service" primary_unit.After,
        std.array.elem "aspen-vault.service" primary_unit.After,
        std.array.elem "onix-creds-agent.socket" primary_unit.After,
        primary_svc.Type == "oneshot",
        primary_svc.User == "brittonr",
        primary_svc.Group == "brittonr",
        primary_svc.NoNewPrivileges == "true",
        primary_svc.ProtectSystem == "strict",
        primary_svc.PrivateTmp == "true",
        primary_svc.InaccessiblePaths == ["/run/secrets"],
        primary_svc.ReadWritePaths == ["/var/lib/kiln-mantle"],
        primary_svc.ExecStart == "/run/current-system/sw/bin/nu --no-config-file /etc/mantle-ca/run-ca-sync.nu",
        std.array.elem "MANTLE_CA_HOST_ROLE=primary" primary_svc.Environment,
        primary_timer.OnBootSec == "45s",
        primary_timer.OnUnitActiveSec == "5min",
        primary_timer.RandomizedDelaySec == "10s",
        primary_timer.Persistent == "true",
        primary_timer.Unit == "mantle-ca-sync.service",
        primary.units."mantle-ca-sync.timer".wanted_by == ["timers.target"],
        std.array.elem "MANTLE_CA_HOST_ROLE=failover" failover_svc.Environment,
        failover_timer.OnBootSec == "45s",
        failover_timer.OnUnitActiveSec == "5min",
        failover_timer.RandomizedDelaySec == "90s",
        failover_timer.Persistent == "true",
        failover.units."mantle-ca-sync.timer".wanted_by == ["timers.target"],

        # Tmpfiles provisioning /mantle/store, mantle-store-state, and all 5 unified CA directories under state_root
        std.array.elem "d /mantle/store 0755 root root -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/mantle-store-state 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/state 0750 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/trees 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/hyperstore 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/receipts 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/roots 0755 brittonr brittonr -" primary.tmpfiles,

        # Positive & fail-closed negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_defaults),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_defaults & { host_name | force = "aspen3", host_role | force = "failover", randomized_delay_sec | force = "90s" }
          )
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_name | force = "" }))
          "host_name must be a non-empty hostname",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_name | force = "aspen2/../bad" }))
          "host_name must be a non-empty hostname",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_role | force = "standby" }))
          "host_role must be strictly 'primary' or 'failover'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/nix/store/bad-state" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/tmp/kiln-mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/var/tmp/kiln-mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/run/kiln-mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/var/lib/../etc/mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/nix/store" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/mantle/../etc/store" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/mantle/" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { creds_socket | force = "/run/secrets/onix-creds.sock" }))
          "creds_socket must be a safe AF_UNIX socket path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { creds_socket | force = "/nix/store/aaaa-creds/socket" }))
          "creds_socket must be a safe AF_UNIX socket path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { creds_socket | force = "/run/onix-creds/../socket" }))
          "creds_socket must be a safe AF_UNIX socket path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { peers_file | force = "/etc/kiln/../shadow" }))
          "peers_file must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { cas_url | force = "http://0.0.0.0:7780" }))
          "cas_url must be a valid single-line http(s):// URL",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { aspen_vault_url | force = "ftp://127.0.0.1:8443" }))
          "aspen_vault_url must be a valid single-line http(s):// URL",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { sync_interval | force = "bogus" }))
          "sync_interval must be a valid positive systemd duration",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { randomized_delay_sec | force = "10s\nBad=1" }))
          "randomized_delay_sec must be a valid positive systemd duration",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_bin | force = "/nix/store/0000-mantle/bin/mantle" }))
          "mantle_bin must be a safe non-store absolute executable path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { nu_bin | force = "/run/current-system/sw/bin/nix" }))
          "nu_bin must be a safe non-store absolute executable path",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
