# Native OnixOS PostgreSQL database server (`postgresql.service` +
# `postgresql.target`):
#
# Preserves existing durable cluster state under `$PGDATA` (default
# `/var/lib/postgresql/17`) owned by static `postgres:postgres` (`uid=71`,
# `gid=71`), binds strictly to loopback/Unix socket (`/run/postgresql`,
# `listen_addresses = 'localhost'`, port `5432`), renders declarative
# `/etc/postgresql/{postgresql.conf,pg_hba.conf,pg_ident.conf}` without
# mutating `$PGDATA` on cutover, uses pure Nushell `ExecStartPre` (only runs
# `initdb` when `$PGDATA/PG_VERSION` is absent) and `ExecStartPost` (waits for
# `pg_isready` and idempotently ensures configured roles and databases), and
# provides `postgresql.target` so downstream units like `matrix-synapse.service`
# (`Requires=postgresql.target`, `After=postgresql.target`) order cleanly.
#
# Parity target: nixpkgs services/databases/postgresql.nix + aspen1 live
# PostgreSQL 17.11 configuration.
fun onix =>
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let pg_quote = fun s =>
    let escaped = s |> std.string.replace "'" "''" in
    "'%{escaped}'"
  in
  let pg_value = fun v =>
    if std.is_bool v then
      if v then "on" else "off"
    else if std.is_number v then
      std.to_string v
    else
      pg_quote v
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_pg_identifier = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z_][A-Za-z0-9_-]{0,62}$" v
  in
  let is_locale_token = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9._-]+$" v
  in
  let is_loopback_token = fun token =>
    token == "localhost" || token == "127.0.0.1" || token == "::1"
  in
  let is_loopback_listen_addresses = fun v =>
    if !(std.is_string v) then
      false
    else if v == "" then
      true
    else
      let parts =
        v
        |> std.string.split ","
        |> std.array.map std.string.trim
      in
      std.array.length parts > 0 && std.array.all is_loopback_token parts
  in
  let is_config_key = fun v =>
    std.is_string v && std.string.is_match "^[a-z][a-z0-9_.]*$" v
  in
  let is_single_line = fun v =>
    std.is_string v && !(std.string.contains "\n" v) && !(std.string.contains "\r" v)
  in
  let is_config_scalar = fun v =>
    std.is_bool v || std.is_number v || is_single_line v
  in
  let has_duplicates = fun xs =>
    let unique_count =
      xs
      |> std.array.fold_left
        (fun acc item =>
          if std.record.has_field item acc then acc else std.record.insert item true acc
        )
        {}
      |> std.record.fields
      |> std.array.length
    in
    unique_count != std.array.length xs
  in
  let dedup = fun xs =>
    xs
    |> std.array.fold_left
      (fun acc x => if std.array.elem x acc then acc else acc @ [x])
      []
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let PgIdentifier = std.contract.from_predicate is_pg_identifier in
  let LocaleToken = std.contract.from_predicate is_locale_token in
  let ListenAddresses = std.contract.from_predicate is_loopback_listen_addresses in
  let ConfigScalar = std.contract.from_predicate is_config_scalar in
  let PgUserSpec = {
    name | PgIdentifier,
    superuser | Bool | default = false,
  }
  in
  let PgDatabaseSpec = {
    name | PgIdentifier,
    owner | PgIdentifier | optional,
    encoding | LocaleToken | optional,
    lc_collate | LocaleToken | optional,
    lc_ctype | LocaleToken | optional,
    template | PgIdentifier | optional,
  }
  in
  let default_authentication =
    std.string.join
      "\n"
      [
        "local all postgres         peer map=postgres",
        "local all all              peer",
        "host  all all 127.0.0.1/32 md5",
        "host  all all ::1/128      md5",
      ]
    ++ "\n"
  in
  let forbidden_secret_fields = [
    "password",
    "superuser_password",
    "pgpass",
    "ssl_key_content",
    "private_key",
  ]
  in
  let forbidden_config_keys = [
    "ssl_passphrase_command",
  ]
  in
  let _validate_settings_impl = fun cfg =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let setting_keys = std.record.fields cfg.settings in
    let bad_setting_keys = setting_keys |> std.array.filter (fun k => !(is_config_key k)) in
    let secret_setting_keys =
      setting_keys
      |> std.array.filter (fun k => std.array.elem k forbidden_config_keys)
    in
    let bad_setting_vals =
      cfg.settings
      |> std.record.values
      |> std.array.filter (fun v => !(is_config_scalar v))
    in
    let user_names = cfg.ensure_users |> std.array.map (fun u => u.name) in
    let bad_user_names = user_names |> std.array.filter (fun n => !(is_pg_identifier n)) in
    let db_names = cfg.ensure_databases |> std.array.map (fun d => d.name) in
    let bad_db_names = db_names |> std.array.filter (fun n => !(is_pg_identifier n)) in
    let bad_db_owners =
      cfg.ensure_databases
      |> std.array.filter (fun d => std.record.has_field "owner" d && !(is_pg_identifier d.owner))
    in
    let bad_db_templates =
      cfg.ensure_databases
      |> std.array.filter (fun d => std.record.has_field "template" d && !(is_pg_identifier d.template))
    in
    let bad_db_locales =
      cfg.ensure_databases
      |> std.array.filter (fun d =>
        (std.record.has_field "encoding" d && !(is_locale_token d.encoding))
        || (std.record.has_field "lc_collate" d && !(is_locale_token d.lc_collate))
        || (std.record.has_field "lc_ctype" d && !(is_locale_token d.lc_ctype))
      )
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "postgresql rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if cfg.uid == 0 || cfg.gid == 0 then
      'Error { message = "postgresql must run as an unprivileged static user/group (uid and gid must be non-zero)" }
    else if !(is_absolute_path cfg.state_dir) || cfg.state_dir == "/" then
      'Error { message = "postgresql state_dir must be a non-root absolute path" }
    else if !(is_absolute_path cfg.data_dir) || cfg.data_dir == "/" then
      'Error { message = "postgresql data_dir must be a non-root absolute path" }
    else if !(is_absolute_path cfg.runtime_dir) || cfg.runtime_dir == "/" then
      'Error { message = "postgresql runtime_dir must be a non-root absolute path" }
    else if !(is_loopback_listen_addresses cfg.listen_addresses) then
      'Error { message = "postgresql requires loopback-only listen_addresses (empty, localhost, 127.0.0.1, or ::1), got '%{cfg.listen_addresses}'" }
    else if !(is_pg_identifier cfg.super_user) then
      'Error { message = "postgresql super_user must be a valid PostgreSQL identifier" }
    else if std.array.length secret_setting_keys > 0 then
      'Error { message = "postgresql rejects forbidden config keys in settings: %{std.string.join ", " secret_setting_keys}" }
    else if std.array.length bad_setting_keys > 0 then
      'Error { message = "postgresql settings keys must be lowercase identifiers: %{std.string.join ", " bad_setting_keys}" }
    else if std.array.length bad_setting_vals > 0 then
      'Error { message = "postgresql settings values must be booleans, numbers, or single-line strings" }
    else if std.array.length bad_user_names > 0 then
      'Error { message = "postgresql ensure_users names must be valid PostgreSQL identifiers" }
    else if has_duplicates user_names then
      'Error { message = "postgresql ensure_users must not contain duplicate role names" }
    else if std.array.length bad_db_names > 0 then
      'Error { message = "postgresql ensure_databases names must be valid PostgreSQL identifiers" }
    else if has_duplicates db_names then
      'Error { message = "postgresql ensure_databases must not contain duplicate database names" }
    else if std.array.length bad_db_owners > 0 then
      'Error { message = "postgresql ensure_databases owner must be a valid PostgreSQL identifier" }
    else if std.array.length bad_db_templates > 0 then
      'Error { message = "postgresql ensure_databases template must be a valid PostgreSQL identifier" }
    else if std.array.length bad_db_locales > 0 then
      'Error { message = "postgresql ensure_databases encoding/lc_collate/lc_ctype must be safe locale tokens" }
    else if cfg.startup_timeout_seconds <= 0 then
      'Error { message = "postgresql startup_timeout_seconds must be positive" }
    else
      'Ok
  in
  let render_user_record = fun u =>
    let role_lit = pg_quote u.name in
    let check_sql = "SELECT 1 FROM pg_roles WHERE rolname = %{role_lit}" in
    let attrs = if u.superuser then "LOGIN SUPERUSER" else "LOGIN" in
    let create_sql = "CREATE ROLE \"%{u.name}\" %{attrs}" in
    "{ check_sql: %{nu_quote check_sql}, create_sql: %{nu_quote create_sql} }"
  in
  let render_database_record = fun db =>
    let db_lit = pg_quote db.name in
    let check_sql = "SELECT 1 FROM pg_database WHERE datname = %{db_lit}" in
    let clauses =
      (if std.record.has_field "encoding" db then ["ENCODING = %{pg_quote db.encoding}"] else [])
      @ (if std.record.has_field "lc_collate" db then ["LC_COLLATE = %{pg_quote db.lc_collate}"] else [])
      @ (if std.record.has_field "lc_ctype" db then ["LC_CTYPE = %{pg_quote db.lc_ctype}"] else [])
      @ (if std.record.has_field "owner" db then ["OWNER = \"%{db.owner}\""] else [])
      @ (if std.record.has_field "template" db then ["TEMPLATE = \"%{db.template}\""] else [])
    in
    let create_sql =
      if std.array.length clauses > 0 then
        "CREATE DATABASE \"%{db.name}\" %{std.string.join " " clauses}"
      else
        "CREATE DATABASE \"%{db.name}\""
    in
    let owner_name = if std.record.has_field "owner" db then db.owner else "" in
    let owner_check_sql =
      if owner_name != "" then
        "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = %{db_lit}"
      else
        ""
    in
    let owner_alter_sql =
      if owner_name != "" then
        "ALTER DATABASE \"%{db.name}\" OWNER TO \"%{owner_name}\""
      else
        ""
    in
    "{ check_sql: %{nu_quote check_sql}, create_sql: %{nu_quote create_sql}, owner: %{nu_quote owner_name}, owner_check_sql: %{nu_quote owner_check_sql}, owner_alter_sql: %{nu_quote owner_alter_sql} }"
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/postgresql",
        description = "Native OnixOS PostgreSQL server (postgresql.service + postgresql.target) with static postgres:postgres (uid/gid 71), non-destructive PGDATA preservation, loopback-only listener, declarative /etc/postgresql config, and pure-Nushell initdb/readiness scripts.",
        categories = ["database", "postgresql", "storage"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use nixpkgs services.postgresql; this module emits native OnixOS systemd-host postgresql.service, postgresql.target, static postgres:postgres user/group (71:71), /etc/postgresql config, and pure-Nushell pre-start/post-start scripts.",
          },
        ],
      },
      packages = [
        "coreutils",
        "glibc-locales",
        "nushell",
        "postgresql",
        "tzdata",
      ],
      roles.host = {
        user
          | doc "Static system user owning state_dir/data_dir and running postgresql.service."
          | onix.UnixName
          | default
          = "postgres",
        group
          | doc "Static system group owning state_dir/data_dir."
          | onix.UnixName
          | default
          = "postgres",
        uid
          | doc "Static numeric UID for postgres (71 matches NixOS ids.uids.postgres)."
          | std.number.Nat
          | default
          = 71,
        gid
          | doc "Static numeric GID for postgres (71 matches NixOS ids.gids.postgres)."
          | std.number.Nat
          | default
          = 71,
        super_user
          | doc "PostgreSQL superuser role name."
          | PgIdentifier
          | default
          = "postgres",
        state_dir
          | doc "Parent PostgreSQL state directory and postgres user home directory."
          | AbsolutePath
          | default
          = "/var/lib/postgresql",
        data_dir
          | doc "PostgreSQL cluster PGDATA directory (preserved untouched when PG_VERSION exists)."
          | AbsolutePath
          | default
          = "/var/lib/postgresql/17",
        runtime_dir
          | doc "Unix domain socket directory for PostgreSQL."
          | AbsolutePath
          | default
          = "/run/postgresql",
        listen_addresses
          | doc "Loopback-only TCP listen_addresses (empty string for Unix socket only, or localhost/127.0.0.1/::1)."
          | ListenAddresses
          | default
          = "localhost",
        port
          | doc "TCP and Unix socket port for PostgreSQL."
          | onix.Port
          | default
          = 5432,
        initdb_args
          | doc "Optional additional arguments passed to initdb when initializing a brand-new PGDATA."
          | Array onix.NonEmptyString
          | default
          = [],
        settings
          | doc "Additional postgresql.conf key/value settings merged over defaults."
          | { _ : ConfigScalar }
          | default
          = {},
        extra_authentication
          | doc "Optional pg_hba.conf lines prepended before authentication rules (matching NixOS services.postgresql.authentication)."
          | String
          | default
          = "",
        authentication
          | doc "Base pg_hba.conf rules written to /etc/postgresql/pg_hba.conf."
          | String
          | default
          = default_authentication,
        ident_map
          | doc "pg_ident.conf contents written to /etc/postgresql/pg_ident.conf."
          | String
          | default
          = "postgres postgres postgres\n",
        ensure_users
          | doc "Roles idempotently ensured after startup via pure-Nushell ExecStartPost."
          | Array PgUserSpec
          | default
          = [],
        ensure_databases
          | doc "Databases idempotently ensured after startup via pure-Nushell ExecStartPost."
          | Array PgDatabaseSpec
          | default
          = [],
        startup_timeout_seconds
          | doc "Systemd TimeoutSec and pg_isready wait deadline in seconds."
          | onix.PositiveInteger
          | default
          = 120,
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
      let pg_conf_path = "/etc/postgresql/postgresql.conf" in
      let hba_conf_path = "/etc/postgresql/pg_hba.conf" in
      let ident_conf_path = "/etc/postgresql/pg_ident.conf" in
      let pre_start_path = "/etc/postgresql/pre-start.nu" in
      let post_start_path = "/etc/postgresql/post-start.nu" in
      let default_pg_settings = {
        data_directory = cfg.data_dir,
        hba_file = hba_conf_path,
        ident_file = ident_conf_path,
        jit = "off",
        listen_addresses = cfg.listen_addresses,
        log_destination = "stderr",
        log_line_prefix = "[%p] ",
        port = cfg.port,
        unix_socket_directories = cfg.runtime_dir,
      }
      in
      let merged_pg_settings = default_pg_settings & cfg.settings in
      let postgresql_conf_text =
        (
          ["# Managed by OnixOS postgresql module; do not edit manually."]
          @ (
            merged_pg_settings
            |> std.record.fields
            |> std.array.sort std.string.compare
            |> std.array.map (fun k => "%{k} = %{pg_value (std.record.get k merged_pg_settings)}")
          )
        )
        |> std.string.join "\n"
        |> (fun body => body ++ "\n")
      in
      let extra_hba_trimmed = std.string.trim cfg.extra_authentication in
      let pg_hba_text =
        "# Managed by OnixOS postgresql module; do not edit manually.\n"
        ++ (if extra_hba_trimmed != "" then extra_hba_trimmed ++ "\n\n" else "")
        ++ cfg.authentication
      in
      let pg_ident_text =
        "# Managed by OnixOS postgresql module; do not edit manually.\n"
        ++ cfg.ident_map
      in
      let init_args_list =
        ["-D", cfg.data_dir, "-U", cfg.super_user] @ cfg.initdb_args
      in
      let init_args_nu =
        "["
        ++ (init_args_list |> std.array.map nu_quote |> std.string.join ", ")
        ++ "]"
      in
      let pre_start_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Initialize PGDATA only when PG_VERSION does not exist, preserving any
          # existing cluster (such as aspen1 /var/lib/postgresql/17) untouched.
          let pgdata = %{nu_quote cfg.data_dir}
          let pg_version = ($pgdata | path join "PG_VERSION")
          let init_args: list<string> = %{init_args_nu}

          if not ($pg_version | path exists) {
            mkdir $pgdata
            ^%{p.coreutils}/bin/chmod 0750 $pgdata
            ^%{p.postgresql}/bin/initdb ...$init_args
          }
        "%
      in
      let users_nu =
        "["
        ++ (cfg.ensure_users |> std.array.map render_user_record |> std.string.join ", ")
        ++ "]"
      in
      let databases_nu =
        "["
        ++ (cfg.ensure_databases |> std.array.map render_database_record |> std.string.join ", ")
        ++ "]"
      in
      let max_attempts = std.to_string (cfg.startup_timeout_seconds * 10) in
      let post_start_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Wait for PostgreSQL socket readiness via pg_isready and idempotently
          # ensure configured roles and databases exist without mutating data.
          let pgdata = %{nu_quote cfg.data_dir}
          let socket_dir = %{nu_quote cfg.runtime_dir}
          let port = %{nu_quote (std.to_string cfg.port)}
          let super_user = %{nu_quote cfg.super_user}
          let max_attempts = %{max_attempts}

          mut ready = false
          for _ in 1..$max_attempts {
            let probe = (^%{p.postgresql}/bin/pg_isready -q -h $socket_dir -p $port -U $super_user | complete)
            if $probe.exit_code == 0 {
              $ready = true
              break
            }
            sleep 100ms
          }

          if not $ready {
            print -e $"postgresql: timed out waiting for pg_isready on ($socket_dir):($port)"
            exit 1
          }

          if (($pgdata | path join "standby.signal") | path exists) {
            exit 0
          }

          def run_psql [sql: string] {
            let res = (^%{p.postgresql}/bin/psql -h $socket_dir -p $port -U $super_user -d postgres -v ON_ERROR_STOP=1 -tAc $sql | complete)
            if $res.exit_code != 0 {
              print -e $"postgresql: psql failed for query: ($sql)\n($res.stderr)"
              exit 1
            }
            ($res.stdout | str trim)
          }

          let users: list<record<check_sql: string, create_sql: string>> = %{users_nu}
          for u in $users {
            let exists = (run_psql $u.check_sql)
            if $exists != "1" {
              run_psql $u.create_sql | ignore
            }
          }

          let databases: list<record<check_sql: string, create_sql: string, owner: string, owner_check_sql: string, owner_alter_sql: string>> = %{databases_nu}
          for db in $databases {
            let exists = (run_psql $db.check_sql)
            if $exists != "1" {
              run_psql $db.create_sql | ignore
            }
            if ($db.owner_check_sql | is-not-empty) {
              let cur_owner = (run_psql $db.owner_check_sql)
              if $cur_owner != $db.owner {
                run_psql $db.owner_alter_sql | ignore
              }
            }
          }
        "%
      in
      let runtime_dir_opts =
        if cfg.runtime_dir == "/run/postgresql" then
          {
            RuntimeDirectory = "postgresql",
            RuntimeDirectoryMode = "0755",
          }
        else
          {}
      in
      let state_dir_opts =
        if cfg.state_dir == "/var/lib/postgresql" && std.string.is_match "^/var/lib/postgresql/[A-Za-z0-9._-]+$" cfg.data_dir then
          let rel_data_dir = std.string.replace "/var/lib/" "" cfg.data_dir in
          {
            StateDirectory = "postgresql %{rel_data_dir}",
            StateDirectoryMode = "0750",
          }
        else if cfg.state_dir == "/var/lib/postgresql" then
          {
            StateDirectory = "postgresql",
            StateDirectoryMode = "0750",
          }
        else
          {}
      in
      let jit_disabled =
        merged_pg_settings.jit == "off" || merged_pg_settings.jit == false
      in
      let mdwe_opts =
        if jit_disabled then
          { MemoryDenyWriteExecute = "true" }
        else
          {}
      in
      let rw_paths = dedup [cfg.state_dir, cfg.data_dir, cfg.runtime_dir] in
      {
        output.host = {
          packages = [
            p.postgresql,
            p.nushell,
          ],
          users."%{cfg.user}" = {
            uid = cfg.uid,
            group = cfg.group,
            home = cfg.state_dir,
            description = "PostgreSQL server user",
          },
          groups."%{cfg.group}" = {
            gid = cfg.gid,
          },
          tmpfiles = [
            "d %{cfg.state_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{cfg.runtime_dir} 0755 %{cfg.user} %{cfg.group} -",
          ],
          files = {
            "postgresql/postgresql.conf" = {
              text = postgresql_conf_text,
              mode = "0640",
              user = "root",
              group = cfg.group,
            },
            "postgresql/pg_hba.conf" = {
              text = pg_hba_text,
              mode = "0640",
              user = "root",
              group = cfg.group,
            },
            "postgresql/pg_ident.conf" = {
              text = pg_ident_text,
              mode = "0640",
              user = "root",
              group = cfg.group,
            },
            "postgresql/pre-start.nu" = {
              text = pre_start_script,
              mode = "0755",
            },
            "postgresql/post-start.nu" = {
              text = post_start_script,
              mode = "0755",
            },
          },
          units = {
            "postgresql.service" = {
              sections = {
                Unit = {
                  Description = "PostgreSQL Server",
                  After = ["network.target"],
                  PartOf = ["postgresql.target"],
                  Wants = ["postgresql.target"],
                  RequiresMountsFor = [cfg.data_dir],
                  StartLimitBurst = "5",
                  StartLimitIntervalSec = "605",
                  X-Restart-Triggers = std.hash 'Sha256 (postgresql_conf_text ++ pg_hba_text ++ pg_ident_text),
                },
                Service =
                  {
                    Type = "notify",
                    User = cfg.user,
                    Group = cfg.group,
                    Environment = [
                      "LOCALE_ARCHIVE=%{p."glibc-locales"}/lib/locale/locale-archive",
                      "PATH=%{p.postgresql}/bin:%{p.coreutils}/bin",
                      "PGDATA=%{cfg.data_dir}",
                      "PGPORT=%{std.to_string cfg.port}",
                      "TZDIR=%{p.tzdata}/share/zoneinfo",
                    ],
                    ExecStartPre = "%{p.nushell}/bin/nu --no-config-file %{pre_start_path}",
                    ExecStart = "%{p.postgresql}/bin/postgres -D %{cfg.data_dir} -c config_file=%{pg_conf_path}",
                    ExecStartPost = "%{p.nushell}/bin/nu --no-config-file %{post_start_path}",
                    ExecReload = "%{p.coreutils}/bin/kill -HUP $MAINPID",
                    KillMode = "mixed",
                    KillSignal = "SIGINT",
                    TimeoutSec = std.to_string cfg.startup_timeout_seconds,
                    Restart = "always",
                    RestartSec = "5s",
                    UMask = "0027",
                    CapabilityBoundingSet = "",
                    DevicePolicy = "closed",
                    LockPersonality = "true",
                    NoNewPrivileges = "true",
                    PrivateDevices = "true",
                    PrivateMounts = "true",
                    PrivateTmp = "true",
                    ProcSubset = "pid",
                    ProtectClock = "true",
                    ProtectControlGroups = "true",
                    ProtectHome = "true",
                    ProtectHostname = "true",
                    ProtectKernelLogs = "true",
                    ProtectKernelModules = "true",
                    ProtectKernelTunables = "true",
                    ProtectProc = "invisible",
                    ProtectSystem = "strict",
                    ReadWritePaths = rw_paths,
                    RemoveIPC = "true",
                    RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_NETLINK", "AF_UNIX"],
                    RestrictNamespaces = "true",
                    RestrictRealtime = "true",
                    RestrictSUIDSGID = "true",
                    SystemCallArchitectures = "native",
                    SystemCallFilter = ["@system-service", "~@privileged", "~@resources"],
                  }
                  & runtime_dir_opts
                  & state_dir_opts
                  & mdwe_opts,
              },
              wanted_by = ["multi-user.target"],
            },
            "postgresql.target" = {
              sections = {
                Unit = {
                  Description = "PostgreSQL",
                  Requires = ["postgresql.service"],
                  After = ["postgresql.service"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          },
          firewall = {
            allowed_tcp_ports = [],
            allowed_udp_ports = [],
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        "glibc-locales" = "/nix/store/00000000000000000000000000000000-glibc-locales",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        postgresql = "/nix/store/00000000000000000000000000000000-postgresql",
        tzdata = "/nix/store/00000000000000000000000000000000-tzdata",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "postgresql",
              role_name = 'host,
              instance_name = "postgresql",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output.host
          | onix.host.HostOutput
      in
      let aspen1 =
        run {
          extra_authentication = "local all niks3 peer",
          settings = {
            jit = "off",
            max_wal_senders = 3,
            wal_level = "replica",
          },
          ensure_users = [
            { name = "matrix-synapse" },
            { name = "niks3" },
          ],
          ensure_databases = [
            {
              name = "matrix-synapse",
              owner = "matrix-synapse",
              encoding = "UTF8",
              lc_collate = "C",
              lc_ctype = "C",
              template = "template0",
            },
            {
              name = "niks3",
              owner = "niks3",
            },
          ],
        }
      in
      let minimal = run {} in
      let svc_unit = aspen1.units."postgresql.service" in
      let svc = svc_unit.sections.Service in
      let tgt_unit = aspen1.units."postgresql.target" in
      let pg_conf = aspen1.files."postgresql/postgresql.conf".text in
      let pg_hba = aspen1.files."postgresql/pg_hba.conf".text in
      let pg_ident = aspen1.files."postgresql/pg_ident.conf".text in
      let pre_nu = aspen1.files."postgresql/pre-start.nu".text in
      let post_nu = aspen1.files."postgresql/post-start.nu".text in
      let all_file_keys = std.record.fields aspen1.files in
      let plain_cfg = {
        user = "postgres",
        group = "postgres",
        uid = 71,
        gid = 71,
        super_user = "postgres",
        state_dir = "/var/lib/postgresql",
        data_dir = "/var/lib/postgresql/17",
        runtime_dir = "/run/postgresql",
        listen_addresses = "localhost",
        port = 5432,
        initdb_args = [],
        settings = {},
        extra_authentication = "",
        authentication = default_authentication,
        ident_map = "postgres postgres postgres\n",
        ensure_users = [],
        ensure_databases = [],
        startup_timeout_seconds = 120,
      }
      in
      [
        # Positive: static postgres:postgres (71:71) & tmpfiles
        aspen1.users.postgres.uid == 71,
        aspen1.users.postgres.group == "postgres",
        aspen1.users.postgres.home == "/var/lib/postgresql",
        aspen1.groups.postgres.gid == 71,
        aspen1.tmpfiles
        == [
          "d /var/lib/postgresql 0750 postgres postgres -",
          "d /run/postgresql 0755 postgres postgres -",
        ],

        # Positive: postgresql.service + postgresql.target ordering & environment
        svc_unit.wanted_by == ["multi-user.target"],
        svc_unit.sections.Unit.After == ["network.target"],
        svc_unit.sections.Unit.PartOf == ["postgresql.target"],
        svc_unit.sections.Unit.Wants == ["postgresql.target"],
        svc_unit.sections.Unit.RequiresMountsFor == ["/var/lib/postgresql/17"],
        tgt_unit.wanted_by == ["multi-user.target"],
        tgt_unit.sections.Unit.Requires == ["postgresql.service"],
        tgt_unit.sections.Unit.After == ["postgresql.service"],
        svc.Type == "notify",
        svc.User == "postgres",
        svc.Group == "postgres",
        svc.RuntimeDirectory == "postgresql",
        svc.StateDirectory == "postgresql postgresql/17",
        svc.StateDirectoryMode == "0750",
        std.array.elem "PGDATA=/var/lib/postgresql/17" svc.Environment,
        std.array.elem "PGPORT=5432" svc.Environment,
        std.array.elem "LOCALE_ARCHIVE=/nix/store/00000000000000000000000000000000-glibc-locales/lib/locale/locale-archive" svc.Environment,
        std.array.elem "TZDIR=/nix/store/00000000000000000000000000000000-tzdata/share/zoneinfo" svc.Environment,
        svc.ExecStartPre == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/postgresql/pre-start.nu",
        svc.ExecStart == "/nix/store/00000000000000000000000000000000-postgresql/bin/postgres -D /var/lib/postgresql/17 -c config_file=/etc/postgresql/postgresql.conf",
        svc.ExecStartPost == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/postgresql/post-start.nu",
        svc.ProtectSystem == "strict",
        svc.NoNewPrivileges == "true",
        svc.MemoryDenyWriteExecute == "true",
        aspen1.firewall.allowed_tcp_ports == [],
        aspen1.firewall.allowed_udp_ports == [],

        # Positive: declarative config files preserve aspen1 PostgreSQL 17 settings
        std.string.contains "data_directory = '/var/lib/postgresql/17'\n" pg_conf,
        std.string.contains "hba_file = '/etc/postgresql/pg_hba.conf'\n" pg_conf,
        std.string.contains "ident_file = '/etc/postgresql/pg_ident.conf'\n" pg_conf,
        std.string.contains "jit = 'off'\n" pg_conf,
        std.string.contains "listen_addresses = 'localhost'\n" pg_conf,
        std.string.contains "max_wal_senders = 3\n" pg_conf,
        std.string.contains "port = 5432\n" pg_conf,
        std.string.contains "unix_socket_directories = '/run/postgresql'\n" pg_conf,
        std.string.contains "wal_level = 'replica'\n" pg_conf,
        std.string.contains "local all niks3 peer\n" pg_hba,
        std.string.contains "local all postgres         peer map=postgres\n" pg_hba,
        std.string.contains "postgres postgres postgres\n" pg_ident,

        # Positive: pure Nushell pre-start (non-destructive PG_VERSION guard) & post-start (pg_isready + ensure users/dbs)
        !(all_file_keys |> std.array.any (fun k => std.string.is_match "\\.(sh|py)$" k)),
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" pre_nu,
        std.string.contains "PG_VERSION" pre_nu,
        std.string.contains "if not ($pg_version | path exists)" pre_nu,
        std.string.contains "initdb" pre_nu,
        !(std.string.contains "rm " pre_nu),
        !(std.string.contains "/bin/sh" pre_nu),
        !(std.string.contains "/bin/bash" pre_nu),
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" post_nu,
        std.string.contains "pg_isready" post_nu,
        std.string.contains "matrix-synapse" post_nu,
        std.string.contains "LC_COLLATE = 'C'" post_nu,
        std.string.contains "TEMPLATE = \\\"template0\\\"" post_nu,
        !(std.string.contains "/bin/sh" post_nu),
        !(std.string.contains "/bin/bash" post_nu),
        std.string.contains "let users: list<record<check_sql: string, create_sql: string>> = []" minimal.files."postgresql/post-start.nu".text,

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addresses | force = "*" }))
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addresses | force = "0.0.0.0" }))
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { uid | force = 0 }))
          "unprivileged",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { gid | force = 0 }))
          "unprivileged",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { data_dir | force = "relative/pg" }))
          "non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { data_dir | force = "/" }))
          "non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { password = "leaked" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { settings | force = { ssl_passphrase_command = "echo secret" } }))
          "forbidden config keys",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { ensure_users | force = [{ name = "bad; DROP TABLE" }] }))
          "valid PostgreSQL identifiers",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { ensure_users | force = [{ name = "app" }, { name = "app" }] }))
          "duplicate role names",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { ensure_databases | force = [{ name = "db1" }, { name = "db1" }] }))
          "duplicate database names",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
