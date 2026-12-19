# Native Zero-Nix OnixOS `systemd-host` RustFS Object Storage Cluster, Authority
# Backup/Restore Probe, Drift S3 Provisioner, Kache-RustFS Daemon, and
# Celld / Celld-Site Durable Objects Fleet.
#
# Parity target:
#   - modules/rustfs/default.nix (server + backup roles)
#   - modules/drift-rustfs/nixos.nix
#   - modules/kache-rustfs/default.nix (`kache-nix-rust` retired: zero-Nix!)
#   - modules/celld/default.nix (`celld` lab + `celld-site` production + ingress)
#   - inventory/services/services.ncl (`rustfs-cluster`, `rustfs-authority-backup`,
#     `kache-rustfs`, `celld-lab`, `celld-site`)
#
# Zero-Nix / zero-Clan-vars invariants:
#   - Zero `nix` / `nix-store` packages (`kache-nix-rust` is retired).
#   - Default `credentials_mode = 'socket` delivers all S3/RustFS credentials
#     via systemd `LoadCredential=<id>:/run/onix-creds/socket` with ZERO Clan
#     `vars/` artifacts.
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
  let is_ipv4 = fun v =>
    std.is_string v
    && std.string.is_match "^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" v
  in
  let is_bucket_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$" v
  in
  let is_positive_int = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1
  in
  let is_valid_disk_used_pct = fun v =>
    std.is_number v && std.number.is_integer v && v >= 50 && v <= 98
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let Ipv4 = std.contract.from_predicate is_ipv4 in
  let BucketName = std.contract.from_predicate is_bucket_name in
  let DiskUsedPct =
    std.contract.custom (fun label value =>
      if is_valid_disk_used_pct value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid rustfs_max_disk_used_pct '%{std.to_string value}': must be an integer in 50..=98"
        |> std.contract.blame
    )
  in

  let default_cluster_endpoints = [
    "http://100.100.103.95:39000/var/lib/rustfs-cluster",
    "http://100.108.13.4:39000/mnt/usb4-nvme/rustfs-cluster",
    "http://100.110.43.11:39000/datapool/rustfs-cluster",
  ]
  in

  let _validate_settings_impl = fun cfg =>
    if !(is_ipv4 cfg.bind_address) then
      'Error { message = "rustfs-celld-kache: bind_address must be a valid IPv4 address" }
    else if cfg.rustfs_mode != "distributed" && cfg.rustfs_mode != "single" then
      'Error { message = "rustfs-celld-kache: rustfs_mode must be 'distributed' or 'single'" }
    else if cfg.rustfs_mode == "distributed" && std.array.length cfg.cluster_endpoints < 2 then
      'Error { message = "rustfs-celld-kache: distributed rustfs_mode requires >= 2 cluster_endpoints" }
    else if !(is_positive_int cfg.rustfs_min_free_gb) then
      'Error { message = "rustfs-celld-kache: rustfs_min_free_gb must be a positive integer (>= 1)" }
    else if !(is_valid_disk_used_pct cfg.rustfs_max_disk_used_pct) then
      'Error { message = "rustfs-celld-kache: rustfs_max_disk_used_pct must be an integer in 50..=98" }
    else if cfg.api_port == cfg.console_port then
      'Error { message = "rustfs-celld-kache: api_port and console_port must be distinct" }
    else if cfg.backup_enable && std.array.length cfg.backup_buckets == 0 then
      'Error { message = "rustfs-celld-kache: backup_buckets must be non-empty when backup_enable is true" }
    else if cfg.celld_enable && cfg.celld_public_port == cfg.celld_internal_port then
      'Error { message = "rustfs-celld-kache: celld_public_port and celld_internal_port must be distinct" }
    else if cfg.celld_site_enable && (cfg.celld_site_public_port == cfg.celld_site_internal_port || cfg.celld_site_public_port == cfg.celld_site_backend_port) then
      'Error { message = "rustfs-celld-kache: celld_site ports must be distinct" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let load_env_nu_snippet = m%"
    def load_env_file [path: string] {
      mut m = {}
      if ($path | path exists) {
        for raw in (open --raw $path | lines) {
          let line = ($raw | str trim)
          if ($line | is-empty) or ($line | str starts-with "#") {
            continue
          }
          if ($line | str contains "=") {
            let parts = ($line | split row --number 2 "=")
            let k = ($parts | get 0 | str trim)
            let v = ($parts | get 1 | str trim | str trim --char '"' | str trim --char "'")
            if ($k | is-not-empty) {
              $m = ($m | upsert $k $v)
            }
          }
        }
      }
      $m
    }
  "% in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/rustfs-celld-kache",
        description = "Zero-Nix native OnixOS RustFS distributed S3 cluster, authority backup/restore probes, Drift S3 provisioner, Kache-RustFS daemon (kache-nix-rust retired), and Celld + Celld-Site Durable Objects fleet.",
        categories = ["storage", "s3", "cache", "durable-objects"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host RustFS, backup/restore, Drift, Kache-RustFS, and Celld/Celld-Site units with LoadCredential wiring and pure Nushell helpers.",
          },
        ],
      },
      packages = [
        "b3sum",
        "celld",
        "coreutils",
        "diffutils",
        "drift",
        "findutils",
        "kache",
        "minio-client",
        "nginx",
        "nushell",
        "rustfs",
      ],
      roles.host =
        {
          bind_address
            | doc "Host Tailscale/LAN IPv4 address bound by RustFS and Celld nodes."
            | Ipv4
            | default
            = "100.110.43.11",
          firewall_interface
            | doc "Interface opening RustFS and Celld TCP ports."
            | SafeToken
            | default
            = "tailscale0",
          open_firewall
            | doc "Open RustFS and Celld TCP ports on firewall_interface."
            | Bool
            | default
            = true,

          # RustFS server
          rustfs_enable | Bool | default = true,
          rustfs_mode
            | doc "RustFS topology mode: 'distributed' or 'single'."
            | SafeToken
            | default
            = "distributed",
          rustfs_data_dir | AbsolutePath | default = "/datapool/rustfs-cluster",
          rustfs_min_free_gb
            | doc "Minimum free GiB required on the filesystem backing rustfs_data_dir before rustfs.service starts."
            | onix.PositiveInteger
            | default
            = 25,
          rustfs_max_disk_used_pct
            | doc "Maximum allowed disk utilization percentage (50..=98) on rustfs_data_dir before rustfs.service refuses to start."
            | DiskUsedPct
            | default
            = 90,
          api_port | onix.Port | default = 39000,
          console_port | onix.Port | default = 39001,
          enable_console | Bool | default = true,
          cluster_endpoints
            | doc "Distributed RustFS cluster peer endpoint URLs."
            | Array SafeToken
            | default
            = default_cluster_endpoints,
          topology_wait_timeout_seconds | onix.PositiveInteger | default = 120,

          # RustFS authority backup & restore probe
          backup_enable | Bool | default = true,
          backup_target_dir | AbsolutePath | default = "/datapool/rustfs-authority-backup",
          backup_buckets
            | Array BucketName
            | default
            = ["onix-celld-lab", "onix-site-celld", "onix-niks3-metadata-backup"],
          backup_schedule | onix.NonEmptyString | default = "*-*-* 02:45:00",
          backup_retention_days | onix.PositiveInteger | default = 14,
          restore_probe_bucket | BucketName | default = "onix-restore-probe",

          # Drift on RustFS
          drift_enable | Bool | default = true,
          drift_user | onix.UnixName | default = "brittonr",
          drift_bucket | BucketName | default = "onix-drift",
          drift_prefix | SafeToken | default = "drift/v1",
          drift_region | SafeToken | default = "us-east-1",

          # Kache-RustFS (kache-nix-rust retired in zero-Nix OnixOS)
          kache_enable | Bool | default = true,
          kache_user | onix.UnixName | default = "brittonr",
          kache_group | onix.UnixName | default = "users",
          kache_cache_dir | AbsolutePath | default = "/var/cache/kache-nix/user-brittonr",
          kache_cache_max_size | SafeToken | default = "32GiB",
          kache_bucket | BucketName | default = "onix-kache",
          kache_prefix | SafeToken | default = "artifacts",
          kache_region | SafeToken | default = "us-east-1",
          kache_provision_storage | Bool | default = true,

          # Celld lab node
          celld_enable | Bool | default = true,
          celld_state_dir | AbsolutePath | default = "/var/lib/celld-lab",
          celld_bucket | BucketName | default = "onix-celld-lab",
          celld_public_port | onix.Port | default = 39200,
          celld_internal_port | onix.Port | default = 39201,
          celld_provision_storage | Bool | default = true,

          # Celld-Site production node + trailing-slash nginx ingress
          celld_site_enable | Bool | default = true,
          celld_site_state_dir | AbsolutePath | default = "/var/lib/celld-site",
          celld_site_bucket | BucketName | default = "onix-site-celld",
          celld_site_public_port | onix.Port | default = 32110,
          celld_site_internal_port | onix.Port | default = 32111,
          celld_site_backend_port | onix.Port | default = 32112,
          celld_site_provision_storage | Bool | default = true,
          celld_region | SafeToken | default = "us-east-1",
          celld_lease_ttl_ms | onix.PositiveInteger | default = 10000,
          celld_shutdown_drain_ms | onix.PositiveInteger | default = 25000,

          # Zero-Clan-vars credential wiring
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
          rustfs_env_path
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/rustfs/credentials/rustfs.env",
          drift_env_path
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/rustfs/credentials/drift.env",
          kache_env_path
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/rustfs/credentials/kache.env",
          celld_env_path
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/celld-lab/credentials/celld.env",
          celld_site_env_path
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/celld-site/credentials/celld-site.env",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let host_name = args.machine_name in
      let storage_authority = "%{cfg.bind_address}:%{std.to_string cfg.api_port}" in
      let storage_endpoint = "http://%{storage_authority}" in
      let rustfs_volumes =
        if cfg.rustfs_mode == "distributed" then
          std.string.join " " cfg.cluster_endpoints
        else
          cfg.rustfs_data_dir
      in

      let rustfs_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "rustfs-env" cfg.rustfs_env_path).directive
      in
      let drift_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "drift-env" cfg.drift_env_path).directive
      in
      let kache_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "kache-env" cfg.kache_env_path).directive
      in
      let celld_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "celld-env" cfg.celld_env_path).directive
      in
      let celld_site_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "celld-site-env" cfg.celld_site_env_path).directive
      in

      let check_rustfs_headroom_nu = m%"
        #!%{p.nushell}/bin/nu
        let data_dir = %{nu_quote cfg.rustfs_data_dir}
        let min_free_gb = %{std.to_string cfg.rustfs_min_free_gb}
        let max_used_pct = %{std.to_string cfg.rustfs_max_disk_used_pct}
        let probe_path = if ($data_dir | path exists) { $data_dir } else { ($data_dir | path dirname) }

        let df_res = (^%{p.coreutils}/bin/df -Pk -- $probe_path | complete)
        if $df_res.exit_code != 0 {
          print -e $"rustfs disk headroom guard: df -Pk failed on ($probe_path): ($df_res.stderr | str trim)"
          exit 1
        }
        let rows = ($df_res.stdout | lines | skip 1 | where {|line| ($line | str trim | is-not-empty) })
        if ($rows | is-empty) {
          print -e $"rustfs disk headroom guard: df -Pk returned no filesystem row for ($probe_path)"
          exit 1
        }
        let parsed = ($rows | last | parse --regex '(?P<avail_kb>\d+)\s+(?P<used_pct>\d+)%\s+(?P<mount>/.*)$')
        if ($parsed | is-empty) {
          print -e $"rustfs disk headroom guard: unable to parse df -Pk output for ($probe_path)"
          exit 1
        }
        let entry = ($parsed | first)
        let avail_kb = ($entry.avail_kb | into int)
        let free_gb = ($avail_kb // 1048576)
        let used_pct = ($entry.used_pct | into int)
        let mount = $entry.mount
        if ($free_gb < $min_free_gb) or ($used_pct >= $max_used_pct) {
          print -e $"rustfs disk headroom guard REFUSED start on ($data_dir) \(mount ($mount)\): free=($free_gb)GiB < min ($min_free_gb)GiB or used=($used_pct)% >= max ($max_used_pct)%"
          exit 1
        }
      "% in

      let rustfs_headroom_policy_json =
        std.serialize 'Json {
          schema = "onix.rustfs-headroom-policy.v1",
          data_dir = cfg.rustfs_data_dir,
          min_free_gb = cfg.rustfs_min_free_gb,
          max_disk_used_pct = cfg.rustfs_max_disk_used_pct,
          fail_closed = true,
        }
      in

      let run_rustfs_nu = m%"
        #!%{p.nushell}/bin/nu
        %{load_env_nu_snippet}
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let env_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "rustfs-env") | path exists) {
          $cred_dir | path join "rustfs-env"
        } else {
          %{nu_quote cfg.rustfs_env_path}
        }
        let creds = (load_env_file $env_path)
        let ak = ($creds | get -o RUSTFS_ACCESS_KEY | default "")
        let sk = ($creds | get -o RUSTFS_SECRET_KEY | default "")
        if ($ak | is-empty) or ($sk | is-empty) {
          print -e "rustfs: RUSTFS_ACCESS_KEY and RUSTFS_SECRET_KEY credentials are required"
          exit 1
        }
        with-env $creds {
          exec %{p.rustfs}/bin/rustfs
        }
      "% in

      let backup_buckets_nu =
        cfg.backup_buckets |> std.array.map nu_quote |> std.string.join ", "
      in
      let backup_nu = m%"
        #!%{p.nushell}/bin/nu
        %{load_env_nu_snippet}
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let env_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "rustfs-env") | path exists) {
          $cred_dir | path join "rustfs-env"
        } else {
          %{nu_quote cfg.rustfs_env_path}
        }
        let creds = (load_env_file $env_path)
        let ak = ($creds | get RUSTFS_ACCESS_KEY)
        let sk = ($creds | get RUSTFS_SECRET_KEY)
        let target_dir = %{nu_quote cfg.backup_target_dir}
        let snap_root = ($target_dir | path join "snapshots")
        let latest_link = ($target_dir | path join "latest")
        let ts = (^%{p.coreutils}/bin/date -u +%Y%m%dT%H%M%SZ | str trim)
        let staging = ($target_dir | path join $".partial-($ts)")
        let completed = ($snap_root | path join $ts)
        let mc_cfg = (^%{p.coreutils}/bin/mktemp -d | str trim)

        try {
          ^%{p.coreutils}/bin/install -d -m 0700 $target_dir $snap_root $staging
          let mc_host = $"http://($ak):($sk)@%{storage_authority}"
          for bucket in [%{backup_buckets_nu}] {
            mut ok = false
            for attempt in 1..3 {
              let res = (with-env { MC_CONFIG_DIR: $mc_cfg, MC_HOST_source: $mc_host } {
                ^%{p."minio-client"}/bin/mc mirror $"source/($bucket)" ($staging | path join $bucket) --config-dir $mc_cfg | complete
              })
              if $res.exit_code == 0 {
                $ok = true
                break
              }
              if $attempt < 3 { sleep 2sec }
            }
            if not $ok {
              print -e $"RustFS bucket backup failed after 3 attempts: ($bucket)"
              exit 1
            }
          }

          let files = (
            ^%{p.findutils}/bin/find $staging -type f ! -name MANIFEST.b3 -printf '%P\n'
            | lines
            | where {|f| $f | is-not-empty }
            | sort
          )
          mut manifest_lines = []
          for rel in $files {
            let hash = (^%{p.b3sum}/bin/b3sum --no-names ($staging | path join $rel) | str trim)
            $manifest_lines = ($manifest_lines | append $"($hash)  ./($rel)")
          }
          let manifest_path = ($staging | path join "MANIFEST.b3")
          ($manifest_lines | str join "\n") + "\n" | save -f $manifest_path
          ^%{p.coreutils}/bin/chmod 0600 $manifest_path
          ^%{p.coreutils}/bin/mv $staging $completed
          ^%{p.coreutils}/bin/ln -sfn $completed $latest_link
          ^%{p.findutils}/bin/find $snap_root -mindepth 1 -maxdepth 1 -type d -mtime +%{std.to_string cfg.backup_retention_days} -exec %{p.coreutils}/bin/rm -rf -- "{}" +
          rm -rf $mc_cfg
        } catch {|err|
          rm -rf $mc_cfg
          if ($staging | path exists) { rm -rf $staging }
          error make { msg: $err.msg }
        }
      "% in

      let restore_probe_nu = m%"
        #!%{p.nushell}/bin/nu
        %{load_env_nu_snippet}
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let env_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "rustfs-env") | path exists) {
          $cred_dir | path join "rustfs-env"
        } else {
          %{nu_quote cfg.rustfs_env_path}
        }
        let creds = (load_env_file $env_path)
        let ak = ($creds | get RUSTFS_ACCESS_KEY)
        let sk = ($creds | get RUSTFS_SECRET_KEY)
        let latest_link = %{nu_quote "%{cfg.backup_target_dir}/latest"}
        let snapshot = (^%{p.coreutils}/bin/readlink -f $latest_link | str trim)
        if not ($snapshot | path exists) {
          print -e "rustfs-authority-restore-probe: latest snapshot missing"
          exit 1
        }
        cd $snapshot
        ^%{p.b3sum}/bin/b3sum --check MANIFEST.b3

        let sample_obj = (^%{p.findutils}/bin/find $snapshot -type f ! -name MANIFEST.b3 -print -quit | str trim)
        if ($sample_obj | is-empty) {
          print -e "rustfs-authority-restore-probe: no objects in snapshot"
          exit 1
        }

        let mc_cfg = (^%{p.coreutils}/bin/mktemp -d | str trim)
        let restored = (^%{p.coreutils}/bin/mktemp | str trim)
        let probe_bucket = %{nu_quote cfg.restore_probe_bucket}
        let mc_host = $"http://($ak):($sk)@%{storage_authority}"
        try {
          with-env { MC_CONFIG_DIR: $mc_cfg, MC_HOST_source: $mc_host } {
            ^%{p."minio-client"}/bin/mc mb --ignore-existing $"source/($probe_bucket)" --config-dir $mc_cfg
            ^%{p."minio-client"}/bin/mc cp $sample_obj $"source/($probe_bucket)/restore-probe-object" --config-dir $mc_cfg
            ^%{p."minio-client"}/bin/mc cp $"source/($probe_bucket)/restore-probe-object" $restored --config-dir $mc_cfg
          }
          ^%{p.diffutils}/bin/cmp $sample_obj $restored
        } catch {|err|
          with-env { MC_CONFIG_DIR: $mc_cfg, MC_HOST_source: $mc_host } {
            ^%{p."minio-client"}/bin/mc rm --recursive --force $"source/($probe_bucket)" --config-dir $mc_cfg | complete | ignore
            ^%{p."minio-client"}/bin/mc rb --force $"source/($probe_bucket)" --config-dir $mc_cfg | complete | ignore
          }
          rm -rf $mc_cfg
          rm -f $restored
          error make { msg: $err.msg }
        }
        with-env { MC_CONFIG_DIR: $mc_cfg, MC_HOST_source: $mc_host } {
          ^%{p."minio-client"}/bin/mc rm --recursive --force $"source/($probe_bucket)" --config-dir $mc_cfg | complete | ignore
          ^%{p."minio-client"}/bin/mc rb --force $"source/($probe_bucket)" --config-dir $mc_cfg | complete | ignore
        }
        rm -rf $mc_cfg
        rm -f $restored
      "% in

      let mk_s3_provision_nu = fun svc_label cred_name env_fallback key_var secret_var bucket_name policy_name policy_file => m%"
        #!%{p.nushell}/bin/nu
        %{load_env_nu_snippet}
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let admin_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "rustfs-env") | path exists) {
          $cred_dir | path join "rustfs-env"
        } else {
          %{nu_quote cfg.rustfs_env_path}
        }
        let svc_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join %{nu_quote cred_name}) | path exists) {
          $cred_dir | path join %{nu_quote cred_name}
        } else {
          %{nu_quote env_fallback}
        }
        let admin_creds = (load_env_file $admin_path)
        let svc_creds = (load_env_file $svc_path)
        let admin_ak = ($admin_creds | get RUSTFS_ACCESS_KEY)
        let admin_sk = ($admin_creds | get RUSTFS_SECRET_KEY)
        let svc_ak = ($svc_creds | get %{key_var})
        let svc_sk = ($svc_creds | get %{secret_var})

        let mc_cfg = (^%{p.coreutils}/bin/mktemp -d | str trim)
        let mc_host = $"http://($admin_ak):($admin_sk)@%{storage_authority}"
        try {
          mut ready = false
          for _ in 1..30 {
            let res = (with-env { MC_CONFIG_DIR: $mc_cfg, MC_HOST_rustfs: $mc_host } {
              ^%{p."minio-client"}/bin/mc mb --ignore-existing %{nu_quote "rustfs/%{bucket_name}"} --config-dir $mc_cfg | complete
            })
            if $res.exit_code == 0 {
              $ready = true
              break
            }
            sleep 3sec
          }
          if not $ready {
            print -e "%{svc_label}: RustFS at %{storage_endpoint} did not become ready"
            exit 1
          }
          with-env { MC_CONFIG_DIR: $mc_cfg, MC_HOST_rustfs: $mc_host } {
            $"($svc_ak)\n($svc_sk)\n" | ^%{p."minio-client"}/bin/mc admin user add rustfs --config-dir $mc_cfg
            ^%{p."minio-client"}/bin/mc admin policy create rustfs %{nu_quote policy_name} %{nu_quote policy_file} --config-dir $mc_cfg
            ^%{p."minio-client"}/bin/mc admin policy attach rustfs %{nu_quote policy_name} --user $svc_ak --config-dir $mc_cfg
          }
          rm -rf $mc_cfg
        } catch {|err|
          rm -rf $mc_cfg
          error make { msg: $err.msg }
        }
      "% in

      let run_kache_nu = m%"
        #!%{p.nushell}/bin/nu
        %{load_env_nu_snippet}
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let env_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "kache-env") | path exists) {
          $cred_dir | path join "kache-env"
        } else {
          %{nu_quote cfg.kache_env_path}
        }
        let creds = (load_env_file $env_path)
        with-env $creds {
          ^%{p.kache}/bin/kache daemon stop | complete | ignore
          exec %{p.kache}/bin/kache daemon run
        }
      "% in

      let mk_run_celld_nu = fun cred_name env_fallback => m%"
        #!%{p.nushell}/bin/nu
        %{load_env_nu_snippet}
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let env_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join %{nu_quote cred_name}) | path exists) {
          $cred_dir | path join %{nu_quote cred_name}
        } else {
          %{nu_quote env_fallback}
        }
        let creds = (load_env_file $env_path)
        with-env $creds {
          exec %{p.celld}/bin/celld
        }
      "% in

      let drift_policy_json =
        let account_root = "arn:aws:s3:::%{cfg.drift_bucket}/%{cfg.drift_prefix}/users/%{cfg.drift_user}" in
        std.serialize 'Json {
          Version = "2012-10-17",
          Statement = [
            {
              Sid = "BucketObjects",
              Effect = "Allow",
              Action = ["s3:GetObject", "s3:PutObject"],
              Resource = [
                "%{account_root}/state.json",
                "%{account_root}/blobs/*",
              ],
            },
          ],
        }
      in
      let drift_client_json =
        std.serialize 'Json {
          sync_enabled = true,
          user_id = cfg.drift_user,
          device_id = host_name,
          s3 = {
            endpoint = storage_endpoint,
            bucket = cfg.drift_bucket,
            prefix = cfg.drift_prefix,
            region = cfg.drift_region,
            access_key_env = "DRIFT_S3_ACCESS_KEY_ID",
            secret_key_env = "DRIFT_S3_SECRET_ACCESS_KEY",
            allow_http = true,
          },
        }
      in
      let kache_policy_json =
        std.serialize 'Json {
          Version = "2012-10-17",
          Statement = [
            {
              Sid = "BucketList",
              Effect = "Allow",
              Action = ["s3:ListBucket", "s3:GetBucketLocation"],
              Resource = ["arn:aws:s3:::%{cfg.kache_bucket}"],
            },
            {
              Sid = "BucketObjects",
              Effect = "Allow",
              Action = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload"],
              Resource = ["arn:aws:s3:::%{cfg.kache_bucket}/*"],
            },
          ],
        }
      in
      let kache_config_toml = m%"
        [cache]
        local_store = %{nu_quote cfg.kache_cache_dir}
        local_max_size = %{nu_quote cfg.kache_cache_max_size}
        local_only = false
        daemon_idle_timeout_secs = 0
        prefetch_enabled = false

        [cache.remote]
        type = "s3"
        endpoint = %{nu_quote storage_endpoint}
        bucket = %{nu_quote cfg.kache_bucket}
        region = %{nu_quote cfg.kache_region}
        prefix = %{nu_quote cfg.kache_prefix}
      "% in
      let mk_celld_policy_json = fun bucket_name =>
        std.serialize 'Json {
          Version = "2012-10-17",
          Statement = [
            {
              Effect = "Allow",
              Action = ["s3:*"],
              Resource = [
                "arn:aws:s3:::%{bucket_name}",
                "arn:aws:s3:::%{bucket_name}/*",
              ],
            },
          ],
        }
      in
      let celld_site_ingress_conf = m%"
        pid /run/celld-site-ingress/nginx.pid;
        error_log stderr warn;
        events { }
        http {
          access_log off;
          server {
            listen %{cfg.bind_address}:%{std.to_string cfg.celld_site_public_port};
            location / {
              rewrite ^(.+)/$ $1 break;
              proxy_pass http://%{cfg.bind_address}:%{std.to_string cfg.celld_site_backend_port};
              proxy_http_version 1.1;
              proxy_set_header Host $http_host;
              proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
              proxy_set_header X-Forwarded-Proto $scheme;
            }
          }
        }
      "% in

      let rustfs_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target", "tailscaled.service"] ["network-online.target", "tailscaled.service"]
      in
      let provision_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target", "rustfs.service", "tailscaled.service"] ["network-online.target", "rustfs.service", "tailscaled.service"]
      in

      let rustfs_unit =
        if cfg.rustfs_enable then
          {
            "rustfs.service" = {
              sections = {
                Unit =
                  {
                    Description = "RustFS object storage cluster node",
                    Documentation = "https://rustfs.com/docs/",
                    RequiresMountsFor = cfg.rustfs_data_dir,
                  }
                  & rustfs_ordering,
                Service = {
                  Type = "notify",
                  NotifyAccess = "main",
                  User = "rustfs",
                  Group = "rustfs",
                  LoadCredential = [rustfs_cred],
                  Environment = [
                    "RUSTFS_ADDRESS=%{cfg.bind_address}:%{std.to_string cfg.api_port}",
                    "RUSTFS_CONSOLE_ADDRESS=%{cfg.bind_address}:%{std.to_string cfg.console_port}",
                    "RUSTFS_CONSOLE_ENABLE=%{if cfg.enable_console then "true" else "false"}",
                    "RUSTFS_VOLUMES=%{rustfs_volumes}",
                    "RUSTFS_MIN_FREE_GB=%{std.to_string cfg.rustfs_min_free_gb}",
                    "RUSTFS_MAX_DISK_USED_PCT=%{std.to_string cfg.rustfs_max_disk_used_pct}",
                  ],
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/rustfs/bin/check-disk-headroom.nu",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rustfs/bin/run-rustfs.nu",
                  LimitNOFILE = "1048576",
                  LimitNPROC = "32768",
                  TasksMax = "infinity",
                  Restart = "always",
                  RestartSec = "10s",
                  SendSIGKILL = "false",
                  TimeoutStartSec = "%{std.to_string (cfg.topology_wait_timeout_seconds + 30)}s",
                  TimeoutStopSec = "30s",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  ProtectHome = "true",
                  PrivateTmp = "true",
                  PrivateDevices = "true",
                  ProtectClock = "true",
                  ProtectKernelTunables = "true",
                  ProtectKernelModules = "true",
                  ProtectControlGroups = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = [cfg.rustfs_data_dir],
                  RestrictSUIDSGID = "true",
                  RestrictRealtime = "true",
                  CapabilityBoundingSet = "",
                  AmbientCapabilities = "",
                  LockPersonality = "true",
                  MemoryDenyWriteExecute = "true",
                  RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6", "AF_NETLINK"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let backup_units =
        if cfg.backup_enable then
          {
            "rustfs-authority-backup.service" = {
              sections = {
                Unit =
                  {
                    Description = "Back up authoritative RustFS buckets",
                    RequiresMountsFor = cfg.backup_target_dir,
                  }
                  & rustfs_ordering,
                Service = {
                  Type = "oneshot",
                  LoadCredential = [rustfs_cred],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rustfs/bin/authority-backup.nu",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = [cfg.backup_target_dir],
                  CapabilityBoundingSet = "",
                  AmbientCapabilities = "",
                  LockPersonality = "true",
                  RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                },
              },
            },
            "rustfs-authority-backup.timer" = {
              sections = {
                Unit = {
                  Description = "Schedule authoritative RustFS bucket backups",
                },
                Timer = {
                  OnCalendar = cfg.backup_schedule,
                  Persistent = "true",
                  Unit = "rustfs-authority-backup.service",
                },
              },
              wanted_by = ["timers.target"],
            },
            "rustfs-authority-restore-probe.service" = {
              sections = {
                Unit =
                  {
                    Description = "Verify one bounded RustFS object restore",
                    RequiresMountsFor = cfg.backup_target_dir,
                  }
                  & rustfs_ordering,
                Service = {
                  Type = "oneshot",
                  LoadCredential = [rustfs_cred],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rustfs/bin/authority-restore-probe.nu",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ReadOnlyPaths = [cfg.backup_target_dir],
                  CapabilityBoundingSet = "",
                  AmbientCapabilities = "",
                  LockPersonality = "true",
                  RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                },
              },
            },
          }
        else
          {}
      in

      let drift_units =
        if cfg.drift_enable then
          {
            "drift-rustfs-provision.service" = {
              sections = {
                Unit =
                  {
                    Description = "Provision private Drift storage on RustFS",
                    Requires = "rustfs.service",
                  }
                  & provision_ordering,
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  LoadCredential = [rustfs_cred, drift_cred],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rustfs/bin/drift-provision.nu",
                  TimeoutStartSec = "60",
                  UMask = "0077",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  NoNewPrivileges = "true",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let kache_units =
        if cfg.kache_enable then
          (
            if cfg.kache_provision_storage then
              {
                "kache-rustfs-storage-provision.service" = {
                  sections = {
                    Unit =
                      {
                        Description = "Provision bucket-scoped RustFS storage for Kache",
                        Before = "kache-rustfs.service",
                      }
                      & provision_ordering,
                    Service = {
                      Type = "oneshot",
                      RemainAfterExit = "true",
                      LoadCredential = [rustfs_cred, kache_cred],
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rustfs/bin/kache-provision.nu",
                      UMask = "0077",
                      NoNewPrivileges = "true",
                      PrivateTmp = "true",
                      ProtectHome = "true",
                      ProtectSystem = "strict",
                      CapabilityBoundingSet = "",
                      AmbientCapabilities = "",
                      LockPersonality = "true",
                      RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
              }
            else
              {}
          )
          & {
            "kache-rustfs.service" = {
              sections = {
                Unit =
                  {
                    Description = "Interactive Kache daemon with RustFS remote storage",
                    RequiresMountsFor = cfg.kache_cache_dir,
                    StartLimitIntervalSec = "0",
                  }
                  & (
                    credentials.socket_unit_ordering
                      cfg.credentials_mode
                      (["network-online.target", "tailscaled.service"] @ (if cfg.kache_provision_storage then ["kache-rustfs-storage-provision.service"] else []))
                      (["network-online.target", "tailscaled.service"] @ (if cfg.kache_provision_storage then ["kache-rustfs-storage-provision.service"] else []))
                  ),
                Service = {
                  User = cfg.kache_user,
                  Group = cfg.kache_group,
                  LoadCredential = [kache_cred],
                  Environment = [
                    "KACHE_CONFIG=/etc/kache-rustfs/config.toml",
                    "KACHE_CACHE_DIR=%{cfg.kache_cache_dir}",
                    "KACHE_DAEMON_IDLE_TIMEOUT=0",
                    "KACHE_LOCAL_ONLY=0",
                    "KACHE_LOG=kache=info",
                  ],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/rustfs/bin/run-kache.nu",
                  Restart = "always",
                  RestartSec = "5",
                  UMask = "0077",
                  ReadWritePaths = [cfg.kache_cache_dir],
                  NoNewPrivileges = "true",
                  PrivateDevices = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ProtectControlGroups = "true",
                  ProtectKernelModules = "true",
                  ProtectKernelTunables = "true",
                  CapabilityBoundingSet = "",
                  AmbientCapabilities = "",
                  LockPersonality = "true",
                  RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  SystemCallArchitectures = "native",
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "kache-rustfs-gc.service" = {
              sections = {
                Unit = {
                  Description = "Garbage-collect local Kache store",
                  After = "kache-rustfs.service",
                  RequiresMountsFor = cfg.kache_cache_dir,
                },
                Service = {
                  Type = "oneshot",
                  User = cfg.kache_user,
                  Group = cfg.kache_group,
                  Environment = [
                    "KACHE_CONFIG=/etc/kache-rustfs/config.toml",
                    "KACHE_CACHE_DIR=%{cfg.kache_cache_dir}",
                  ],
                  ExecStart = "%{p.kache}/bin/kache gc",
                  Nice = "19",
                  IOSchedulingClass = "idle",
                  UMask = "0077",
                  ReadWritePaths = [cfg.kache_cache_dir],
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                },
              },
            },
            "kache-rustfs-gc.timer" = {
              sections = {
                Unit = { Description = "Daily Kache store garbage collection" },
                Timer = { OnCalendar = "daily", Persistent = "true" },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in

      let mk_celld_units = fun name state_dir bucket_name pub_port int_port backend_port provision_flag cred_directive run_script prov_script =>
        let listen_port = if backend_port > 0 then backend_port else pub_port in
        let prov_name = "%{name}-storage-provision.service" in
        let celld_ordering =
          credentials.socket_unit_ordering
            cfg.credentials_mode
            (["network-online.target", "tailscaled.service"] @ (if provision_flag then [prov_name] else []))
            ["network-online.target", "tailscaled.service"]
        in
        (
          if provision_flag then
            std.record.from_array [
              {
                field = prov_name,
                value = {
                  sections = {
                    Unit =
                      {
                        Description = "Provision bucket-scoped RustFS storage for %{name}",
                        Before = "%{name}.service",
                      }
                      & provision_ordering,
                    Service = {
                      Type = "oneshot",
                      RemainAfterExit = "true",
                      LoadCredential = [rustfs_cred, cred_directive],
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file %{prov_script}",
                      UMask = "0077",
                      NoNewPrivileges = "true",
                      PrivateTmp = "true",
                      ProtectHome = "true",
                      ProtectSystem = "strict",
                      CapabilityBoundingSet = "",
                      AmbientCapabilities = "",
                      LockPersonality = "true",
                      RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
              },
            ]
          else
            {}
        )
        & std.record.from_array [
          {
            field = "%{name}.service",
            value = {
              sections = {
                Unit =
                  {
                    Description = "Self-hosted Durable Objects node %{name}",
                  }
                  & celld_ordering
                  & (if provision_flag then { Requires = prov_name } else {}),
                Service = {
                  Type = "simple",
                  User = name,
                  Group = name,
                  WorkingDirectory = state_dir,
                  LoadCredential = [cred_directive],
                  Environment = [
                    "CELLD_BUCKET=s3://%{bucket_name}",
                    "CELLD_ADDR=%{cfg.bind_address}:%{std.to_string listen_port}",
                    "CELLD_INTERNAL_ADDR=%{cfg.bind_address}:%{std.to_string int_port}",
                    "CELLD_ADVERTISE=%{cfg.bind_address}:%{std.to_string int_port}",
                    "CELLD_WATCH=%{state_dir}",
                    "CELLD_STORAGE_PROBE=1",
                    "CELLD_TTL_MS=%{std.to_string cfg.celld_lease_ttl_ms}",
                    "CELLD_SHUTDOWN_DRAIN_MS=%{std.to_string cfg.celld_shutdown_drain_ms}",
                    "CELLD_DURABILITY=fleet",
                    "CELLD_OUTPUT_GATE=1",
                    "S3_ENDPOINT=%{storage_endpoint}",
                    "AWS_REGION=%{cfg.celld_region}",
                    "RUST_LOG=info",
                  ],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file %{run_script}",
                  Restart = "always",
                  RestartSec = "10",
                  TimeoutStopSec = "35",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  PrivateDevices = "true",
                  PrivateTmp = "true",
                  ProtectClock = "true",
                  ProtectControlGroups = "true",
                  ProtectHome = "true",
                  ProtectKernelLogs = "true",
                  ProtectKernelModules = "true",
                  ProtectKernelTunables = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = [state_dir],
                  CapabilityBoundingSet = "",
                  AmbientCapabilities = "",
                  LockPersonality = "true",
                  RemoveIPC = "true",
                  RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  SystemCallArchitectures = "native",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          },
        ]
      in

      let celld_units =
        if cfg.celld_enable then
          mk_celld_units "celld" cfg.celld_state_dir cfg.celld_bucket cfg.celld_public_port cfg.celld_internal_port 0 cfg.celld_provision_storage celld_cred "/etc/rustfs/bin/run-celld.nu" "/etc/rustfs/bin/celld-provision.nu"
        else
          {}
      in
      let celld_site_units =
        if cfg.celld_site_enable then
          (mk_celld_units "celld-site" cfg.celld_site_state_dir cfg.celld_site_bucket cfg.celld_site_public_port cfg.celld_site_internal_port cfg.celld_site_backend_port cfg.celld_site_provision_storage celld_site_cred "/etc/rustfs/bin/run-celld-site.nu" "/etc/rustfs/bin/celld-site-provision.nu")
          & {
            "celld-site-ingress.service" = {
              sections = {
                Unit = {
                  Description = "Trailing-slash compatibility ingress for celld-site",
                  After = "celld-site.service",
                  Requires = "celld-site.service",
                },
                Service = {
                  Type = "simple",
                  ExecStart = "%{p.nginx}/bin/nginx -c /etc/celld-site/ingress.conf -p /run/celld-site-ingress -g 'daemon off;'",
                  DynamicUser = "true",
                  RuntimeDirectory = "celld-site-ingress",
                  Restart = "always",
                  RestartSec = "10",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  PrivateDevices = "true",
                  PrivateTmp = "true",
                  ProtectClock = "true",
                  ProtectControlGroups = "true",
                  ProtectHome = "true",
                  ProtectKernelLogs = "true",
                  ProtectKernelModules = "true",
                  ProtectKernelTunables = "true",
                  ProtectSystem = "strict",
                  CapabilityBoundingSet = "",
                  AmbientCapabilities = "",
                  LockPersonality = "true",
                  RemoveIPC = "true",
                  RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  SystemCallArchitectures = "native",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let opened_tcp_ports =
        (if cfg.rustfs_enable then [cfg.api_port] @ (if cfg.enable_console then [cfg.console_port] else []) else [])
        @ (if cfg.celld_enable then [cfg.celld_public_port, cfg.celld_internal_port] else [])
        @ (if cfg.celld_site_enable then [cfg.celld_site_public_port, cfg.celld_site_internal_port] else [])
      in
      let fw_interfaces =
        if cfg.open_firewall && std.array.length opened_tcp_ports > 0 then
          std.record.from_array [{ field = cfg.firewall_interface, value = { allowed_tcp_ports = opened_tcp_ports } }]
        else
          {}
      in

      let artifact_specs =
        (if cfg.rustfs_enable || cfg.backup_enable then [{ path = cfg.rustfs_env_path, secret = true }] else [])
        @ (if cfg.drift_enable then [{ path = cfg.drift_env_path, secret = true }] else [])
        @ (if cfg.kache_enable then [{ path = cfg.kache_env_path, secret = true }] else [])
        @ (if cfg.celld_enable then [{ path = cfg.celld_env_path, secret = true }] else [])
        @ (if cfg.celld_site_enable then [{ path = cfg.celld_site_env_path, secret = true }] else [])
      in

      {
        output =
          {
            host = {
              users =
                (if cfg.rustfs_enable then { rustfs = { group = "rustfs", home = cfg.rustfs_data_dir, description = "RustFS object storage" } } else {})
                & (if cfg.celld_enable then { celld = { group = "celld", home = cfg.celld_state_dir, description = "Celld lab Durable Objects node" } } else {})
                & (if cfg.celld_site_enable then { "celld-site" = { group = "celld-site", home = cfg.celld_site_state_dir, description = "Celld site Durable Objects node" } } else {}),
              groups =
                (if cfg.rustfs_enable then { rustfs = {} } else {})
                & (if cfg.celld_enable then { celld = {} } else {})
                & (if cfg.celld_site_enable then { "celld-site" = {} } else {}),
              packages = [
                p.rustfs,
                p."minio-client",
                p.kache,
                p.celld,
                p.drift,
                p.nushell,
              ],
              tmpfiles =
                (if cfg.rustfs_enable then ["d %{cfg.rustfs_data_dir} 0700 rustfs rustfs -"] else [])
                @ (if cfg.backup_enable then ["d %{cfg.backup_target_dir} 0700 root root -", "d %{cfg.backup_target_dir}/snapshots 0700 root root -"] else [])
                @ (if cfg.kache_enable then ["d %{cfg.kache_cache_dir} 0700 %{cfg.kache_user} %{cfg.kache_group} -"] else [])
                @ (if cfg.celld_enable then ["d %{cfg.celld_state_dir} 0700 celld celld -"] else [])
                @ (if cfg.celld_site_enable then ["d %{cfg.celld_site_state_dir} 0700 celld-site celld-site -"] else []),
              firewall = {
                interfaces = fw_interfaces,
              },
              files = {
                "drift-rustfs/policy.json".text = drift_policy_json,
                "drift-rustfs/client.json".text = drift_client_json,
                "kache-rustfs/policy.json".text = kache_policy_json,
                "kache-rustfs/config.toml".text = kache_config_toml,
                "celld/policy.json".text = mk_celld_policy_json cfg.celld_bucket,
                "celld-site/policy.json".text = mk_celld_policy_json cfg.celld_site_bucket,
                "celld-site/ingress.conf".text = celld_site_ingress_conf,
                "rustfs/headroom-policy.json".text = rustfs_headroom_policy_json,
                "rustfs/bin/check-disk-headroom.nu" = { text = check_rustfs_headroom_nu, mode = "0755" },
                "rustfs/bin/run-rustfs.nu" = { text = run_rustfs_nu, mode = "0755" },
                "rustfs/bin/authority-backup.nu" = { text = backup_nu, mode = "0755" },
                "rustfs/bin/authority-restore-probe.nu" = { text = restore_probe_nu, mode = "0755" },
                "rustfs/bin/drift-provision.nu" = {
                  text = mk_s3_provision_nu "drift-rustfs-provision" "drift-env" cfg.drift_env_path "DRIFT_S3_ACCESS_KEY_ID" "DRIFT_S3_SECRET_ACCESS_KEY" cfg.drift_bucket "drift-rustfs-brittonr" "/etc/drift-rustfs/policy.json",
                  mode = "0755",
                },
                "rustfs/bin/kache-provision.nu" = {
                  text = mk_s3_provision_nu "kache-rustfs-storage-provision" "kache-env" cfg.kache_env_path "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" cfg.kache_bucket "kache-rustfs" "/etc/kache-rustfs/policy.json",
                  mode = "0755",
                },
                "rustfs/bin/run-kache.nu" = { text = run_kache_nu, mode = "0755" },
                "rustfs/bin/celld-provision.nu" = {
                  text = mk_s3_provision_nu "celld-storage-provision" "celld-env" cfg.celld_env_path "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" cfg.celld_bucket "celld" "/etc/celld/policy.json",
                  mode = "0755",
                },
                "rustfs/bin/run-celld.nu" = { text = mk_run_celld_nu "celld-env" cfg.celld_env_path, mode = "0755" },
                "rustfs/bin/celld-site-provision.nu" = {
                  text = mk_s3_provision_nu "celld-site-storage-provision" "celld-site-env" cfg.celld_site_env_path "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" cfg.celld_site_bucket "celld-site" "/etc/celld-site/policy.json",
                  mode = "0755",
                },
                "rustfs/bin/run-celld-site.nu" = { text = mk_run_celld_nu "celld-site-env" cfg.celld_site_env_path, mode = "0755" },
              },
              units =
                rustfs_unit
                & backup_units
                & drift_units
                & kache_units
                & celld_units
                & celld_site_units,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        b3sum = "/nix/store/00000000000000000000000000000000-b3sum",
        celld = "/nix/store/00000000000000000000000000000000-celld",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        diffutils = "/nix/store/00000000000000000000000000000000-diffutils",
        drift = "/nix/store/00000000000000000000000000000000-drift",
        findutils = "/nix/store/00000000000000000000000000000000-findutils",
        kache = "/nix/store/00000000000000000000000000000000-kache",
        "minio-client" = "/nix/store/00000000000000000000000000000000-minio-client",
        nginx = "/nix/store/00000000000000000000000000000000-nginx",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        rustfs = "/nix/store/00000000000000000000000000000000-rustfs",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "rustfs-celld-kache",
              role_name = 'host,
              instance_name = "rustfs-celld-kache",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let headroom_policy = std.deserialize 'Json sample.files."rustfs/headroom-policy.json".text in
      let headroom_script = sample.files."rustfs/bin/check-disk-headroom.nu".text in
      let rustfs_svc = sample.units."rustfs.service".sections.Service in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # All expected services & timers present; kache-nix-rust retired
        rustfs_svc.Type == "notify",
        rustfs_svc.LoadCredential == ["rustfs-env:/run/onix-creds/socket"],
        std.string.contains "/etc/rustfs/bin/check-disk-headroom.nu" rustfs_svc.ExecStartPre,
        std.array.elem "RUSTFS_MIN_FREE_GB=25" rustfs_svc.Environment,
        std.array.elem "RUSTFS_MAX_DISK_USED_PCT=90" rustfs_svc.Environment,
        std.string.contains "df -Pk -- $probe_path" headroom_script,
        std.string.contains "let min_free_gb = 25" headroom_script,
        std.string.contains "let max_used_pct = 90" headroom_script,
        headroom_policy.schema == "onix.rustfs-headroom-policy.v1",
        headroom_policy.data_dir == "/datapool/rustfs-cluster",
        headroom_policy.min_free_gb == 25,
        headroom_policy.max_disk_used_pct == 90,
        headroom_policy.fail_closed == true,
        sample.units."rustfs-authority-backup.timer".wanted_by == ["timers.target"],
        std.record.has_field "rustfs-authority-restore-probe.service" sample.units,
        std.record.has_field "drift-rustfs-provision.service" sample.units,
        std.record.has_field "kache-rustfs.service" sample.units,
        sample.units."kache-rustfs-gc.timer".wanted_by == ["timers.target"],
        !(std.record.has_field "kache-nix-rust.service" sample.units),
        std.record.has_field "celld.service" sample.units,
        std.record.has_field "celld-site.service" sample.units,
        std.record.has_field "celld-site-ingress.service" sample.units,
        sample.firewall.interfaces.tailscale0.allowed_tcp_ports == [39000, 39001, 39200, 39201, 32110, 32111],

        # Negative contract tests
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { api_port | force = 39001, console_port | force = 39001 }))
          "must be distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rustfs_mode | force = "distributed", cluster_endpoints | force = ["http://127.0.0.1:39000/a"] }))
          "requires >= 2 cluster_endpoints",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rustfs_min_free_gb | force = 0 }))
          "rustfs_min_free_gb must be a positive integer",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rustfs_max_disk_used_pct | force = 49 }))
          "rustfs_max_disk_used_pct must be an integer in 50..=98",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rustfs_max_disk_used_pct | force = 99 }))
          "rustfs_max_disk_used_pct must be an integer in 50..=98",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
