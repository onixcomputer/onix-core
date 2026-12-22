# Native OnixOS encrypted Google Drive union vault and bounded Restic backups:
#
# - `gdrive-vault-mount.service`: rclone FUSE encrypted union mount at
#   `/mnt/gdrive-vault` using setuid `fusermount3`, systemd `LoadCredential`
#   for OAuth configs and crypt secrets, and `ExecStop` unmount.
# - Optional `gdrive-vault-s3.service`: private loopback/LAN cold S3 gateway
#   (`:39100`, never `0.0.0.0`) using `LoadCredential` for the S3 secret key.
# - Optional bounded Restic/rclone backup `<job>.service` + `<job>.timer`
#   units (idle CPU/IO scheduling, bounded `TimeoutStartSec`, soft transfer
#   caps) for dual-account off-site backups (`gdrive-backup-primary`,
#   `gdrive-backup-personal`, etc.).
# - Pure Nushell (`.nu`) scripts and operator wrappers — zero POSIX shell
#   (`.sh`) or Python (`.py`).
#
# Parity target: modules/gdrive-backup/default.nix + schema.ncl +
# inventory/services/services.ncl (`gdrive-vault`, `gdrive-backup-primary`,
# `gdrive-backup-personal` on aspen1).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_private_bind_address = fun address =>
    std.is_string address
    && address != "0.0.0.0"
    && (
      address == "127.0.0.1"
      || address == "::1"
      || std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}$" address
      || std.string.is_match "^192\\.168\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
      || std.string.is_match "^10\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
      || std.string.is_match "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
    )
  in
  let is_job_name = fun k =>
    std.is_string k && std.string.is_match "^[a-zA-Z][a-zA-Z0-9_-]*$" k
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let PrivateBindAddress = std.contract.from_predicate is_private_bind_address in
  let JobNames =
    std.contract.from_predicate (fun value =>
      std.is_record value
      && (std.record.fields value |> std.array.all is_job_name)
    )
  in
  let sorted_fields = fun record => record |> std.record.fields |> std.array.sort std.string.compare in
  let default_excludes = [
    "**/target",
    "**/.cargo-target*",
    "**/node_modules",
    "**/.direnv",
    "**/.cache",
    "**/__pycache__",
    "**/.venv",
    "*.pyc",
    "*.o",
    "/var/cache",
    "/var/tmp",
    "/tmp",
  ]
  in
  let BackupJob = {
    remote_name
      | doc "rclone remote section name inside the sops-decrypted rclone-conf."
      | onix.NonEmptyString
      | default
      = "google-drive",
    repo_prefix
      | doc "Top-level folder on Google Drive holding per-host Restic repositories."
      | onix.NonEmptyString
      | default
      = "Onix-Restic-Fleet",
    rclone_conf_path
      | doc "Path to the sops-decrypted rclone.conf passed via LoadCredential=rclone-conf (rejects raw /run/secrets/...)."
      | credentials.SecretPath,
    restic_password_path
      | doc "Path to the sops-decrypted Restic password passed via LoadCredential=restic-password (rejects raw /run/secrets/...)."
      | credentials.SecretPath,
    paths
      | doc "Filesystem paths to back up (missing paths are skipped cleanly)."
      | Array AbsolutePath
      | default
      = [],
    excludes
      | doc "Restic --exclude patterns."
      | Array onix.NonEmptyString
      | default
      = default_excludes,
    schedule
      | doc "systemd OnCalendar schedule for automated Restic backups."
      | onix.NonEmptyString
      | default
      = "*-*-* 03:30:00",
    randomized_delay_sec
      | doc "systemd timer RandomizedDelaySec jitter."
      | onix.NonEmptyString
      | default
      = "30m",
    keep_daily
      | doc "Number of daily Restic snapshots to retain."
      | onix.PositiveInteger
      | default
      = 7,
    keep_weekly
      | doc "Number of weekly Restic snapshots to retain."
      | onix.PositiveInteger
      | default
      = 4,
    keep_monthly
      | doc "Number of monthly Restic snapshots to retain."
      | onix.PositiveInteger
      | default
      = 6,
    max_transfer
      | doc "Per-run rclone upload cap (--max-transfer --cutoff-mode=soft) below Google Drive's 750G/24h quota."
      | onix.NonEmptyString
      | default
      = "650G",
    tps_limit
      | doc "rclone --tpslimit API request rate cap."
      | onix.PositiveInteger
      | default
      = 8,
    bandwidth_limit
      | doc "Optional rclone --bwlimit cap (e.g. 25M)."
      | onix.NonEmptyString
      | optional,
    enable_timer
      | doc "Enable the scheduled systemd backup timer when paths is non-empty."
      | Bool
      | default
      = true,
    timeout_start_sec
      | doc "Bounded systemd TimeoutStartSec for each backup run."
      | onix.NonEmptyString
      | default
      = "6h",
  }
  in
  let forbidden_secret_fields = [
    "crypt_password",
    "crypt_salt",
    "s3_secret_key",
    "restic_password",
    "rclone_conf",
    "oauth_token",
  ]
  in
  let _validate_settings_impl = fun cfg =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let job_names = sorted_fields cfg.backup_jobs in
    let bad_job_names = job_names |> std.array.filter (fun n => !(is_job_name n)) in
    let forbidden_job_paths =
      job_names
      |> std.array.filter (fun n =>
        let j = cfg.backup_jobs."%{n}" in
        credentials.is_forbidden_secret_path j.rclone_conf_path
        || credentials.is_forbidden_secret_path j.restic_password_path
      )
    in
    let bad_job_paths =
      job_names
      |> std.array.filter (fun n =>
        let j = cfg.backup_jobs."%{n}" in
        !(credentials.is_valid_secret_path j.rclone_conf_path)
        || !(credentials.is_valid_secret_path j.restic_password_path)
        || (j.paths |> std.array.any (fun p => !(is_absolute_path p)))
      )
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "gdrive-vault rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_absolute_path cfg.state_dir) then
      'Error { message = "gdrive-vault state_dir must be an absolute path" }
    else if !(is_absolute_path cfg.mount_point) then
      'Error { message = "gdrive-vault mount_point must be an absolute path" }
    else if credentials.is_forbidden_secret_path cfg.primary_rclone_conf_path
      || credentials.is_forbidden_secret_path cfg.personal_rclone_conf_path
      || credentials.is_forbidden_secret_path cfg.crypt_password_path
      || credentials.is_forbidden_secret_path cfg.crypt_salt_path
      || credentials.is_forbidden_secret_path cfg.s3_secret_key_path then
      'Error { message = "gdrive-vault credential paths reject raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if !(credentials.is_valid_secret_path cfg.primary_rclone_conf_path)
      || !(credentials.is_valid_secret_path cfg.personal_rclone_conf_path)
      || !(credentials.is_valid_secret_path cfg.crypt_password_path)
      || !(credentials.is_valid_secret_path cfg.crypt_salt_path)
      || !(credentials.is_valid_secret_path cfg.s3_secret_key_path) then
      'Error { message = "gdrive-vault credential paths must be valid absolute secret paths" }
    else if !(is_private_bind_address cfg.s3_listen_address) then
      'Error { message = "gdrive-vault s3_listen_address must be loopback or private LAN/tailnet IP (never 0.0.0.0), got '%{cfg.s3_listen_address}'" }
    else if cfg.tps_limit <= 0 then
      'Error { message = "gdrive-vault tps_limit must be positive" }
    else if std.array.length bad_job_names > 0 then
      'Error { message = "gdrive-vault backup_jobs keys must be alphanumeric/hyphen/underscore names: %{std.string.join ", " bad_job_names}" }
    else if std.array.length forbidden_job_paths > 0 then
      'Error { message = "gdrive-vault backup_jobs credential files reject raw /run/secrets paths: %{std.string.join ", " forbidden_job_paths}" }
    else if std.array.length bad_job_paths > 0 then
      'Error { message = "gdrive-vault backup_jobs paths and credential files must be valid absolute paths: %{std.string.join ", " bad_job_paths}" }
    else
      'Ok
  in
  let nu_string_list = fun items =>
    "[" ++ (items |> std.array.map nu_quote |> std.string.join ", ") ++ "]"
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/gdrive-vault",
        description = "Native OnixOS 60 TiB client-side encrypted Google Drive union vault (gdrive-vault-mount.service via fusermount3 + optional gdrive-vault-s3.service) and bounded Restic/rclone backup timers in pure Nushell.",
        categories = ["backup", "storage", "fuse"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/gdrive-backup/default.nix; this module emits native OnixOS systemd-host units, setuid fusermount3 wrapper, /etc/fuse.conf, LoadCredential wiring, and pure Nushell scripts.",
          },
        ],
      },
      packages = [
        "coreutils",
        "fuse3",
        "nushell",
        "rclone",
        "restic",
      ],
      roles.host = {
        vault_name
          | doc "Union remote name inside the rendered runtime rclone.conf."
          | onix.NonEmptyString
          | default
          = "gdrive-vault",
        state_dir
          | doc "Durable local state directory for gdrive-vault metadata and working state."
          | AbsolutePath
          | default
          = "/var/lib/gdrive-vault",
        primary_remote
          | doc "rclone remote name inside primary_rclone_conf_path."
          | onix.NonEmptyString
          | default
          = "google-drive",
        personal_remote
          | doc "rclone remote name inside personal_rclone_conf_path."
          | onix.NonEmptyString
          | default
          = "google-drive-personal",
        vault_folder
          | doc "Top-level folder on each Google Drive storing the encrypted union vault."
          | onix.NonEmptyString
          | default
          = "Onix-Vault",
        primary_rclone_conf_path
          | doc "Path to the sops-decrypted primary Google Drive rclone.conf passed via LoadCredential (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/gdrive-backup-primary/rclone-conf",
        personal_rclone_conf_path
          | doc "Path to the sops-decrypted personal Google Drive rclone.conf passed via LoadCredential (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/gdrive-backup-personal/rclone-conf",
        crypt_password_path
          | doc "Path to the sops-decrypted rclone crypt password passed via LoadCredential (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/gdrive-vault/crypt-password",
        crypt_salt_path
          | doc "Path to the sops-decrypted rclone crypt salt passed via LoadCredential (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/gdrive-vault/crypt-salt",
        mount_enable
          | doc "Enable gdrive-vault-mount.service (FUSE mount at mount_point)."
          | Bool
          | default
          = true,
        mount_point
          | doc "Filesystem mountpoint for the unified encrypted vault."
          | AbsolutePath
          | default
          = "/mnt/gdrive-vault",
        mount_user
          | doc "Local user whose uid/gid owns files inside the FUSE mount."
          | onix.UnixName
          | default
          = "brittonr",
        vfs_cache_max_size
          | doc "Maximum local VFS cache size for the FUSE mount."
          | onix.NonEmptyString
          | default
          = "20G",
        vfs_cache_max_age
          | doc "Maximum age of cached objects in the FUSE VFS cache."
          | onix.NonEmptyString
          | default
          = "24h",
        tps_limit
          | doc "rclone --tpslimit API request rate limit for Google Drive."
          | onix.PositiveInteger
          | default
          = 8,
        s3_enable
          | doc "Enable gdrive-vault-s3.service cold S3 gateway over the encrypted union vault."
          | Bool
          | default
          = false,
        s3_listen_address
          | doc "Loopback or private LAN/tailnet IP address for gdrive-vault-s3.service (never 0.0.0.0)."
          | PrivateBindAddress
          | default
          = "127.0.0.1",
        s3_port
          | doc "TCP port for gdrive-vault-s3.service."
          | onix.Port
          | default
          = 39100,
        s3_access_key_id
          | doc "S3 access key ID paired with the sops-decrypted s3_secret_key_path."
          | onix.NonEmptyString
          | default
          = "onix-gdrive-vault",
        s3_secret_key_path
          | doc "Path to the sops-decrypted S3 secret key passed via LoadCredential (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/gdrive-vault/s3-secret-key",
        s3_open_firewall
          | doc "Open TCP s3_port when s3_enable is true and s3_listen_address is not loopback."
          | Bool
          | default
          = false,
        s3_firewall_interface
          | doc "Optional network interface scoping the s3_port firewall rule (e.g. enp191s0)."
          | onix.NonEmptyString
          | optional,
        install_cli
          | doc "Install pure-Nushell operator CLI wrappers (rclone-gdrive-vault and restic-<job>)."
          | Bool
          | default
          = true,
        backup_jobs
          | doc "Bounded scheduled Restic/rclone off-site backup jobs keyed by systemd unit base name."
          | { _ : BackupJob }
          | JobNames
          | default
          = {},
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

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _validated =
        _validate_settings_impl cfg
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let tps_str = std.to_string cfg.tps_limit in
      let s3_port_str = std.to_string cfg.s3_port in
      let render_conf_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Render a private 0600 rclone.conf combining both Drive OAuth configs,
          # two matching crypt overlays, and the union remote.
          def main [
            out_conf: path
            primary_conf: path
            personal_conf: path
            crypt_pass_file: path
            crypt_salt_file: path
          ] {
            for f in [$primary_conf, $personal_conf, $crypt_pass_file, $crypt_salt_file] {
              if not ($f | path exists) {
                print -e $"gdrive-vault: missing credential file: ($f)"
                exit 1
              }
            }

            let obscured_pass = ((open --raw $crypt_pass_file | str trim) | ^%{p.rclone}/bin/rclone --config /dev/null obscure - | str trim)
            let obscured_salt = ((open --raw $crypt_salt_file | str trim) | ^%{p.rclone}/bin/rclone --config /dev/null obscure - | str trim)
            let primary_raw = (open --raw $primary_conf)
            let personal_raw = (open --raw $personal_conf)

            let overlay = ([
              ""
              "[vault-primary]"
              "type = crypt"
              "remote = %{cfg.primary_remote}:%{cfg.vault_folder}"
              "filename_encryption = standard"
              "directory_name_encryption = true"
              $"password = ($obscured_pass)"
              $"password2 = ($obscured_salt)"
              ""
              "[vault-personal]"
              "type = crypt"
              "remote = %{cfg.personal_remote}:%{cfg.vault_folder}"
              "filename_encryption = standard"
              "directory_name_encryption = true"
              $"password = ($obscured_pass)"
              $"password2 = ($obscured_salt)"
              ""
              "[%{cfg.vault_name}]"
              "type = union"
              "upstreams = vault-primary: vault-personal:"
              "action_policy = epall"
              "create_policy = mfs"
              "search_policy = ff"
              ""
            ] | str join "\n")

            ($"($primary_raw)\n($personal_raw)\n($overlay)") | save --force $out_conf
            ^%{p.coreutils}/bin/chmod 0600 $out_conf
          }
        "%
      in
      let mount_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Mount the unified encrypted Google Drive union vault via rclone FUSE.
          let cred_dir = ($env.CREDENTIALS_DIRECTORY)
          let runtime_dir = ($env.RUNTIME_DIRECTORY)
          let cache_dir = ($env.CACHE_DIRECTORY)
          let conf = ($runtime_dir | path join "rclone.conf")

          ^%{p.nushell}/bin/nu --no-config-file /etc/gdrive-vault/render-conf.nu $conf ($cred_dir | path join "primary-rclone-conf") ($cred_dir | path join "personal-rclone-conf") ($cred_dir | path join "crypt-password") ($cred_dir | path join "crypt-salt")

          let _ = (^%{p.rclone}/bin/rclone --config $conf --tpslimit %{tps_str} mkdir %{nu_quote "%{cfg.primary_remote}:%{cfg.vault_folder}"} | complete)
          let _ = (^%{p.rclone}/bin/rclone --config $conf --tpslimit %{tps_str} mkdir %{nu_quote "%{cfg.personal_remote}:%{cfg.vault_folder}"} | complete)

          let uid = (^%{p.coreutils}/bin/id -u %{nu_quote cfg.mount_user} | str trim)
          let gid = (^%{p.coreutils}/bin/id -g %{nu_quote cfg.mount_user} | str trim)

          ^%{p.rclone}/bin/rclone mount %{nu_quote "%{cfg.vault_name}:"} %{nu_quote cfg.mount_point} --config $conf --allow-other --uid $uid --gid $gid --umask 002 --vfs-cache-mode full --vfs-cache-max-size %{nu_quote cfg.vfs_cache_max_size} --vfs-cache-max-age %{nu_quote cfg.vfs_cache_max_age} --cache-dir $cache_dir --dir-cache-time 72h --poll-interval 1m --vfs-read-chunk-size 64M --tpslimit %{tps_str} --drive-use-trash=false
        "%
      in
      let s3_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Serve the unified encrypted Google Drive union vault over a private S3 gateway.
          let cred_dir = ($env.CREDENTIALS_DIRECTORY)
          let runtime_dir = ($env.RUNTIME_DIRECTORY)
          let conf = ($runtime_dir | path join "rclone.conf")

          ^%{p.nushell}/bin/nu --no-config-file /etc/gdrive-vault/render-conf.nu $conf ($cred_dir | path join "primary-rclone-conf") ($cred_dir | path join "personal-rclone-conf") ($cred_dir | path join "crypt-password") ($cred_dir | path join "crypt-salt")

          let _ = (^%{p.rclone}/bin/rclone --config $conf --tpslimit %{tps_str} mkdir %{nu_quote "%{cfg.primary_remote}:%{cfg.vault_folder}"} | complete)
          let _ = (^%{p.rclone}/bin/rclone --config $conf --tpslimit %{tps_str} mkdir %{nu_quote "%{cfg.personal_remote}:%{cfg.vault_folder}"} | complete)

          let s3_secret = (open --raw ($cred_dir | path join "s3-secret-key") | str trim)
          with-env { RCLONE_AUTH_KEY: $"\"%{cfg.s3_access_key_id},($s3_secret)\"" } {
            ^%{p.rclone}/bin/rclone serve s3 %{nu_quote "%{cfg.vault_name}:"} --config $conf --addr %{nu_quote "%{cfg.s3_listen_address}:%{s3_port_str}"} --vfs-cache-mode off --dir-cache-time 5m --poll-interval 1m --no-modtime --tpslimit %{tps_str} --drive-use-trash=false
          }
        "%
      in
      let vault_cli_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Operator CLI wrapper for the unified encrypted Google Drive union vault.
          def --wrapped main [...args: string] {
            let scratch = (^%{p.coreutils}/bin/mktemp -d | str trim)
            ^%{p.coreutils}/bin/chmod 0700 $scratch
            let conf = ($scratch | path join "rclone.conf")
            let res = (try {
              ^%{p.nushell}/bin/nu --no-config-file /etc/gdrive-vault/render-conf.nu $conf %{nu_quote cfg.primary_rclone_conf_path} %{nu_quote cfg.personal_rclone_conf_path} %{nu_quote cfg.crypt_password_path} %{nu_quote cfg.crypt_salt_path}
              ^%{p.rclone}/bin/rclone --config $conf --tpslimit %{tps_str} --drive-use-trash=false ...$args
              0
            } catch {
              1
            })
            ^%{p.coreutils}/bin/rm -rf -- $scratch
            if $res != 0 { exit $res }
          }
        "%
      in
      let mount_host =
        if cfg.mount_enable then
          {
            files = {
              "fuse.conf".text = "user_allow_other\n",
              "gdrive-vault/mount.nu" = {
                text = mount_script,
                mode = "0755",
              },
            },
            # Identical to mantle-fleet.ncl so both modules merge cleanly on hosts running both.
            wrappers.fusermount3 = {
              source = "%{p.fuse3}/bin/fusermount3",
              setuid = true,
              group = "root",
              permissions = "u+rwx,g+rx,o+rx",
            },
            tmpfiles = [
              "d %{cfg.mount_point} 0755 root root -",
            ],
            units."gdrive-vault-mount.service" = {
              sections = {
                Unit =
                  {
                    Description = "Unified encrypted Google Drive FUSE mount (%{cfg.mount_point})",
                  }
                  & credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"],
                Service = {
                  Type = "notify",
                  NotifyAccess = "all",
                  Environment = [
                    "PATH=/run/wrappers/bin:%{p.fuse3}/bin:%{p.rclone}/bin:%{p.coreutils}/bin",
                  ],
                  LoadCredential = [
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "primary-rclone-conf" cfg.primary_rclone_conf_path).directive,
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "personal-rclone-conf" cfg.personal_rclone_conf_path).directive,
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "crypt-password" cfg.crypt_password_path).directive,
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "crypt-salt" cfg.crypt_salt_path).directive,
                  ],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/gdrive-vault/mount.nu",
                  ExecStop = "/run/wrappers/bin/fusermount3 -uz %{cfg.mount_point}",
                  RuntimeDirectory = "gdrive-vault-mount",
                  RuntimeDirectoryMode = "0700",
                  CacheDirectory = "gdrive-vault-mount",
                  CacheDirectoryMode = "0700",
                  UMask = "0077",
                  Restart = "on-failure",
                  RestartSec = "15s",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let s3_host =
        if cfg.s3_enable then
          {
            files."gdrive-vault/s3.nu" = {
              text = s3_script,
              mode = "0755",
            },
            units."gdrive-vault-s3.service" = {
              sections = {
                Unit =
                  {
                    Description = "Cold S3 gateway over unified encrypted Google Drive vault",
                  }
                  & credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"],
                Service = {
                  Type = "simple",
                  LoadCredential = [
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "primary-rclone-conf" cfg.primary_rclone_conf_path).directive,
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "personal-rclone-conf" cfg.personal_rclone_conf_path).directive,
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "crypt-password" cfg.crypt_password_path).directive,
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "crypt-salt" cfg.crypt_salt_path).directive,
                    (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "s3-secret-key" cfg.s3_secret_key_path).directive,
                  ],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/gdrive-vault/s3.nu",
                  RuntimeDirectory = "gdrive-vault-s3",
                  RuntimeDirectoryMode = "0700",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  LockPersonality = "true",
                  RestrictSUIDSGID = "true",
                  Restart = "on-failure",
                  RestartSec = "15s",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let s3_firewall =
        if cfg.s3_enable && cfg.s3_open_firewall && cfg.s3_listen_address != "127.0.0.1" && cfg.s3_listen_address != "::1" then
          if std.record.has_field "s3_firewall_interface" cfg then
            {
              interfaces."%{cfg.s3_firewall_interface}" = {
                allowed_tcp_ports = [cfg.s3_port],
                allowed_udp_ports = [],
              },
            }
          else
            {
              allowed_tcp_ports = [cfg.s3_port],
              allowed_udp_ports = [],
            }
        else
          {}
      in
      let job_names = sorted_fields cfg.backup_jobs in
      let build_backup_job = fun job_name =>
        let job = cfg.backup_jobs."%{job_name}" in
        let default_repo = "rclone:%{job.remote_name}:%{job.repo_prefix}/%{args.machine_name}" in
        let job_tps = std.to_string job.tps_limit in
        let bw_flags =
          if std.record.has_field "bandwidth_limit" job then
            ["--bwlimit", job.bandwidth_limit]
          else
            []
        in
        let rclone_base_args =
          [
            "--tpslimit",
            job_tps,
            "--max-transfer",
            job.max_transfer,
            "--cutoff-mode=soft",
            "--drive-use-trash=false",
          ]
          @ bw_flags
        in
        let rclone_restic_path = "/etc/gdrive-vault/rclone-restic-%{job_name}.nu" in
        let backup_script_path = "/etc/gdrive-vault/backup-%{job_name}.nu" in
        let rclone_restic_script =
          m%"
            #!%{p.nushell}/bin/nu
            # Bounded rclone backend wrapper invoked by Restic for %{job_name}.
            def --wrapped main [...args: string] {
              let secret = ($env.GDRIVE_RCLONE_CONF? | default %{nu_quote job.rclone_conf_path})
              if not ($secret | path exists) {
                print -e $"rclone-restic-%{job_name}: cannot read ($secret)"
                exit 1
              }
              let scratch = (^%{p.coreutils}/bin/mktemp -d | str trim)
              ^%{p.coreutils}/bin/chmod 0700 $scratch
              let conf = ($scratch | path join "rclone.conf")
              ^%{p.coreutils}/bin/cp -- $secret $conf
              ^%{p.coreutils}/bin/chmod 0600 $conf
              let base_args = %{nu_string_list rclone_base_args}
              # Stream stdin/stdout directly (never buffer via Nushell complete):
              # Restic talks to `rclone serve restic --stdio` over bidirectional
              # HTTP/2 on stdio, so buffering stdout until exit deadlocks requests.
              let rc = (try {
                ^%{p.rclone}/bin/rclone --config $conf ...$base_args ...$args
                0
              } catch {
                if $env.LAST_EXIT_CODE != 0 { $env.LAST_EXIT_CODE } else { 1 }
              })
              ^%{p.coreutils}/bin/rm -rf -- $scratch
              if $rc != 0 { exit $rc }
            }
          "%
        in
        let exclude_flags =
          job.excludes
          |> std.array.flat_map (fun pat => ["--exclude", pat])
        in
        let backup_script =
          m%"
            #!%{p.nushell}/bin/nu
            # Bounded Restic off-site backup runner for %{job_name} -> %{job.remote_name}.
            let cred_dir = ($env.CREDENTIALS_DIRECTORY)
            let rclone_conf = ($cred_dir | path join "rclone-conf")
            let restic_pass = ($cred_dir | path join "restic-password")
            let cache_dir = ($env.CACHE_DIRECTORY? | default "/var/cache/%{job_name}")
            let configured_paths = %{nu_string_list job.paths}
            let existing_paths = ($configured_paths | where {|p| $p | path exists })
            let absent_paths = ($configured_paths | where {|p| not ($p | path exists) })

            for p in $absent_paths {
              print $"%{job_name}: skipping absent path: ($p)"
            }
            if ($existing_paths | is-empty) {
              print "%{job_name}: no existing paths to back up, nothing to do"
              exit 0
            }

            let exclude_args = %{nu_string_list exclude_flags}
            let rclone_prog = %{nu_quote rclone_restic_path}

            with-env {
              GDRIVE_RCLONE_CONF: $rclone_conf
              RESTIC_REPOSITORY: %{nu_quote default_repo}
              RESTIC_PASSWORD_FILE: $restic_pass
              RESTIC_CACHE_DIR: $cache_dir
            } {
              let probe = (^%{p.restic}/bin/restic --option $"rclone.program=($rclone_prog)" snapshots --latest 1 | complete)
              if $probe.exit_code != 0 {
                print "%{job_name}: initializing Restic repository at %{default_repo}"
                ^%{p.restic}/bin/restic --option $"rclone.program=($rclone_prog)" init
              }

              ^%{p.restic}/bin/restic --option $"rclone.program=($rclone_prog)" backup --one-file-system --exclude-caches --tag %{nu_quote "host:%{args.machine_name}"} --tag %{nu_quote "instance:%{job_name}"} ...$exclude_args ...$existing_paths

              ^%{p.restic}/bin/restic --option $"rclone.program=($rclone_prog)" forget --keep-daily %{std.to_string job.keep_daily} --keep-weekly %{std.to_string job.keep_weekly} --keep-monthly %{std.to_string job.keep_monthly} --prune --max-unused 5%
            }
          "%
        in
        let restic_cli_script =
          m%"
            #!%{p.nushell}/bin/nu
            # Operator Restic CLI wrapper for %{job_name}.
            def --wrapped main [...args: string] {
              let repo = ($env.RESTIC_REPOSITORY? | default %{nu_quote default_repo})
              let pass_file = ($env.RESTIC_PASSWORD_FILE? | default %{nu_quote job.restic_password_path})
              with-env {
                RESTIC_REPOSITORY: $repo
                RESTIC_PASSWORD_FILE: $pass_file
              } {
                ^%{p.restic}/bin/restic --option %{nu_quote "rclone.program=%{rclone_restic_path}"} ...$args
              }
            }
          "%
        in
        let has_timer = job.enable_timer && std.array.length job.paths > 0 in
        {
          files =
            {
              "gdrive-vault/rclone-restic-%{job_name}.nu" = {
                text = rclone_restic_script,
                mode = "0755",
              },
              "gdrive-vault/backup-%{job_name}.nu" = {
                text = backup_script,
                mode = "0755",
              },
            }
            & (
              if cfg.install_cli then
                {
                  "gdrive-vault/cli-restic-%{job_name}.nu" = {
                    text = restic_cli_script,
                    mode = "0755",
                  },
                }
              else
                {}
            ),
          wrappers =
            if cfg.install_cli then
              {
                "restic-%{job_name}" = {
                  source_file = "gdrive-vault/cli-restic-%{job_name}.nu",
                  setuid = false,
                },
              }
            else
              {},
          units =
            if has_timer then
              {
                "%{job_name}.service" = {
                  sections = {
                    Unit =
                      {
                        Description = "Encrypted Google Drive Restic backup (%{job_name} -> %{job.remote_name})",
                      }
                      & credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"],
                    Service = {
                      Type = "oneshot",
                      LoadCredential = [
                        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "rclone-conf" job.rclone_conf_path).directive,
                        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "restic-password" job.restic_password_path).directive,
                      ],
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file %{backup_script_path}",
                      CacheDirectory = job_name,
                      CacheDirectoryMode = "0700",
                      TimeoutStartSec = job.timeout_start_sec,
                      PrivateTmp = "true",
                      NoNewPrivileges = "true",
                      UMask = "0077",
                      CPUSchedulingPolicy = "idle",
                      IOSchedulingClass = "idle",
                      Nice = "19",
                    },
                  },
                },
                "%{job_name}.timer" = {
                  sections = {
                    Unit = {
                      Description = "Scheduled Google Drive Restic backup (%{job_name})",
                    },
                    Timer = {
                      OnCalendar = job.schedule,
                      Persistent = "true",
                      RandomizedDelaySec = job.randomized_delay_sec,
                      Unit = "%{job_name}.service",
                    },
                  },
                  wanted_by = ["timers.target"],
                },
              }
            else
              {},
        }
      in
      let job_entries = job_names |> std.array.map build_backup_job in
      let merged_job_files =
        job_entries
        |> std.array.fold_left (fun acc e => acc & e.files) {}
      in
      let merged_job_wrappers =
        job_entries
        |> std.array.fold_left (fun acc e => acc & e.wrappers) {}
      in
      let merged_job_units =
        job_entries
        |> std.array.fold_left (fun acc e => acc & e.units) {}
      in
      let cli_vault_files =
        if cfg.install_cli && (cfg.mount_enable || cfg.s3_enable) then
          {
            "gdrive-vault/cli-rclone-vault.nu" = {
              text = vault_cli_script,
              mode = "0755",
            },
          }
        else
          {}
      in
      let cli_vault_wrappers =
        if cfg.install_cli && (cfg.mount_enable || cfg.s3_enable) then
          {
            "rclone-%{cfg.vault_name}" = {
              source_file = "gdrive-vault/cli-rclone-vault.nu",
              setuid = false,
            },
          }
        else
          {}
      in
      let render_files =
        if cfg.mount_enable || cfg.s3_enable then
          {
            "gdrive-vault/render-conf.nu" = {
              text = render_conf_script,
              mode = "0755",
            },
          }
        else
          {}
      in
      let job_artifact_specs =
        cfg.backup_jobs
        |> std.record.values
        |> std.array.flat_map (fun job =>
          [
            { path = job.rclone_conf_path, shared = true, secret = true },
            { path = job.restic_password_path, shared = true, secret = true },
          ]
        )
      in
      let vault_artifact_specs =
        (
          if cfg.mount_enable || cfg.s3_enable then
            [
              { path = cfg.primary_rclone_conf_path, shared = true, secret = true },
              { path = cfg.personal_rclone_conf_path, shared = true, secret = true },
              { path = cfg.crypt_password_path, shared = true, secret = true },
              { path = cfg.crypt_salt_path, shared = true, secret = true },
            ]
          else
            []
        )
        @ (if cfg.s3_enable then [{ path = cfg.s3_secret_key_path, shared = true, secret = true }] else [])
        @ job_artifact_specs
      in
      {
        output =
          {
            host = {
              packages = [p.rclone, p.restic, p.fuse3, p.nushell],
              tmpfiles =
                ["d %{cfg.state_dir} 0750 root root -"]
                @ (if std.record.has_field "tmpfiles" mount_host then mount_host.tmpfiles else []),
              files =
                render_files
                & (if std.record.has_field "files" mount_host then mount_host.files else {})
                & (if std.record.has_field "files" s3_host then s3_host.files else {})
                & cli_vault_files
                & merged_job_files,
              wrappers =
                (if std.record.has_field "wrappers" mount_host then mount_host.wrappers else {})
                & cli_vault_wrappers
                & merged_job_wrappers,
              units =
                (if std.record.has_field "units" mount_host then mount_host.units else {})
                & (if std.record.has_field "units" s3_host then s3_host.units else {})
                & merged_job_units,
              firewall = s3_firewall,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix vault_artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        fuse3 = "/nix/store/00000000000000000000000000000000-fuse3",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        rclone = "/nix/store/00000000000000000000000000000000-rclone",
        restic = "/nix/store/00000000000000000000000000000000-restic",
      }
      in
      let run_output = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "gdrive-vault",
              role_name = 'host,
              instance_name = "gdrive-vault",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun overrides => (run_output overrides).host | onix.host.HostOutput in
      let aspen1_out =
        run_output {
          s3_enable | force = true,
          s3_listen_address | force = "192.168.1.239",
          s3_port | force = 39100,
          s3_open_firewall | force = true,
          s3_firewall_interface = "enp191s0",
          backup_jobs = {
            "gdrive-backup-primary" = {
              remote_name = "google-drive",
              repo_prefix = "Onix-Restic-Fleet",
              rclone_conf_path = "/run/artifacts/gdrive-backup-primary/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-primary/restic-password",
              schedule = "*-*-* 03:15:00",
              paths = ["/var/lib/vaultwarden", "/var/lib/radicle"],
            },
            "gdrive-backup-personal" = {
              remote_name = "google-drive-personal",
              repo_prefix = "Onix-Restic-Personal",
              rclone_conf_path = "/run/artifacts/gdrive-backup-personal/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-personal/restic-password",
              schedule = "*-*-* 04:45:00",
              paths = ["/var/lib/vaultwarden"],
              bandwidth_limit = "25M",
            },
          },
        }
      in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let mount_only = run {} in
      let mount_unit = aspen1.units."gdrive-vault-mount.service" in
      let s3_unit = aspen1.units."gdrive-vault-s3.service" in
      let primary_svc = aspen1.units."gdrive-backup-primary.service" in
      let primary_timer = aspen1.units."gdrive-backup-primary.timer" in
      let all_file_keys = std.record.fields aspen1.files in
      let all_file_texts = aspen1.files |> std.record.values |> std.array.map (fun f => f.text) in
      let plain_cfg = {
        vault_name = "gdrive-vault",
        state_dir = "/var/lib/gdrive-vault",
        primary_remote = "google-drive",
        personal_remote = "google-drive-personal",
        vault_folder = "Onix-Vault",
        primary_rclone_conf_path = "/run/artifacts/gdrive-backup-primary/rclone-conf",
        personal_rclone_conf_path = "/run/artifacts/gdrive-backup-personal/rclone-conf",
        crypt_password_path = "/run/artifacts/gdrive-vault/crypt-password",
        crypt_salt_path = "/run/artifacts/gdrive-vault/crypt-salt",
        mount_enable = true,
        mount_point = "/mnt/gdrive-vault",
        mount_user = "brittonr",
        vfs_cache_max_size = "20G",
        vfs_cache_max_age = "24h",
        tps_limit = 8,
        s3_enable = false,
        s3_listen_address = "127.0.0.1",
        s3_port = 39100,
        s3_access_key_id = "onix-gdrive-vault",
        s3_secret_key_path = "/run/artifacts/gdrive-vault/s3-secret-key",
        s3_open_firewall = false,
        install_cli = true,
        backup_jobs = {},
      }
      in
      [
        # Positive: preserves /var/lib/gdrive-vault and /mnt/gdrive-vault
        aspen1.tmpfiles
        == [
          "d /var/lib/gdrive-vault 0750 root root -",
          "d /mnt/gdrive-vault 0755 root root -",
        ],
        aspen1.files."fuse.conf".text == "user_allow_other\n",
        aspen1.wrappers.fusermount3.setuid
        && aspen1.wrappers.fusermount3.source == "/nix/store/00000000000000000000000000000000-fuse3/bin/fusermount3",

        # Positive: gdrive-vault-mount.service
        mount_unit.wanted_by == ["multi-user.target"],
        mount_unit.sections.Service.Type == "notify",
        mount_unit.sections.Service.NotifyAccess == "all",
        mount_unit.sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/gdrive-vault/mount.nu",
        mount_unit.sections.Service.ExecStop == "/run/wrappers/bin/fusermount3 -uz /mnt/gdrive-vault",
        std.array.elem "crypt-password:/run/artifacts/gdrive-vault/crypt-password" mount_unit.sections.Service.LoadCredential,
        std.array.elem "primary-rclone-conf:/run/artifacts/gdrive-backup-primary/rclone-conf" mount_unit.sections.Service.LoadCredential,
        aspen1_out.artifacts."gdrive-vault".shared,
        aspen1_out.artifacts."gdrive-vault".files."crypt-password".secret,
        aspen1_out.artifacts."gdrive-vault".files."crypt-salt".secret,
        aspen1_out.artifacts."gdrive-vault".files."s3-secret-key".secret,
        aspen1_out.artifacts."gdrive-backup-primary".shared,
        aspen1_out.artifacts."gdrive-backup-primary".files."rclone-conf".secret,
        aspen1_out.artifacts."gdrive-backup-primary".files."restic-password".secret,
        aspen1_out.artifacts."gdrive-backup-personal".shared,
        aspen1_out.artifacts."gdrive-backup-personal".files."rclone-conf".secret,
        aspen1_out.artifacts."gdrive-backup-personal".files."restic-password".secret,
        credentials.assert_no_dangling_credentials aspen1_out,

        # Positive: optional gdrive-vault-s3.service + firewall
        s3_unit.wanted_by == ["multi-user.target"],
        s3_unit.sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/gdrive-vault/s3.nu",
        std.array.elem "s3-secret-key:/run/artifacts/gdrive-vault/s3-secret-key" s3_unit.sections.Service.LoadCredential,
        aspen1.firewall.interfaces.enp191s0.allowed_tcp_ports == [39100],
        !(std.record.has_field "gdrive-vault-s3.service" mount_only.units),
        mount_only.firewall.allowed_tcp_ports == [],

        # Positive: bounded Restic/rclone backup service + timer units
        primary_svc.sections.Service.Type == "oneshot",
        primary_svc.sections.Service.TimeoutStartSec == "6h",
        primary_svc.sections.Service.CPUSchedulingPolicy == "idle",
        primary_svc.sections.Service.IOSchedulingClass == "idle",
        primary_svc.sections.Service.LoadCredential
        == [
          "rclone-conf:/run/artifacts/gdrive-backup-primary/rclone-conf",
          "restic-password:/run/artifacts/gdrive-backup-primary/restic-password",
        ],
        primary_timer.wanted_by == ["timers.target"],
        primary_timer.sections.Timer.OnCalendar == "*-*-* 03:15:00",
        primary_timer.sections.Timer.Unit == "gdrive-backup-primary.service",
        std.record.has_field "gdrive-backup-personal.service" aspen1.units,
        std.record.has_field "gdrive-backup-personal.timer" aspen1.units,
        std.string.contains "--bwlimit" aspen1.files."gdrive-vault/rclone-restic-gdrive-backup-personal.nu".text,
        # Regression: rclone-restic wrapper MUST stream stdio directly (never `| complete`),
        # otherwise Restic's `rclone serve restic --stdio` HTTP/2 stream deadlocks until timeout.
        !(std.string.contains "| complete" aspen1.files."gdrive-vault/rclone-restic-gdrive-backup-primary.nu".text),
        !(std.string.contains "| complete" aspen1.files."gdrive-vault/rclone-restic-gdrive-backup-personal.nu".text),
        std.string.contains "^/nix/store/00000000000000000000000000000000-rclone/bin/rclone --config $conf ...$base_args ...$args" aspen1.files."gdrive-vault/rclone-restic-gdrive-backup-primary.nu".text,
        std.record.has_field "rclone-gdrive-vault" aspen1.wrappers,
        std.record.has_field "restic-gdrive-backup-primary" aspen1.wrappers,

        # Positive: pure Nushell (zero .sh/.py wrappers, zero /bin/sh or /bin/bash)
        !(all_file_keys |> std.array.any (fun k => std.string.is_match "\\.(sh|py)$" k)),
        !(all_file_texts |> std.array.any (fun t => std.string.contains "/bin/sh" t || std.string.contains "/bin/bash" t)),
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" aspen1.files."gdrive-vault/render-conf.nu".text,
        std.string.contains "obscure -" aspen1.files."gdrive-vault/render-conf.nu".text,

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { s3_listen_address | force = "0.0.0.0" }))
          "never 0.0.0.0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { s3_listen_address | force = "8.8.8.8" }))
          "loopback or private LAN",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { crypt_password = "inline-secret" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mount_point | force = "relative/mnt" }))
          "absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "relative/var" }))
          "absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { crypt_password_path | force = "/run/secrets/vars/gdrive-vault/crypt-password" }))
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
