# Native OnixOS selective least-authority Radicle seed node (`radicle-node.service`)
# and optional loopback-only read-only HTTP gateway (`radicle-httpd.service`) for
# `git.onix.computer` behind Cloudflare Tunnel.
#
# Emits:
# - Static `radicle:radicle` system user/group preserving `/var/lib/radicle`
# - `/etc/radicle/config.json` (`alias`, `externalAddresses`, `seedingPolicy`,
#   optional `connect`/`peers` static peers, `web.pinned.repositories`)
# - `/etc/radicle/seed-policy.json` and pure Nushell policy reconciler
#   (`radicle-policy-reconcile.service` + `.timer`, zero POSIX shell / Python)
# - `radicle-node.service` loading Ed25519 node secret key via systemd
#   `LoadCredential=dev.radicle.node.secret:<path>` (`RAD_HOME=/var/lib/radicle`)
# - Optional `radicle-httpd.service` bound strictly to loopback (`127.0.0.1:8080`)
# - TCP `node_listen_port` (default 8776) firewall opening on `node_firewall_interface`
#
# Parity target: modules/radicle-node/ + inventory/services/services.ncl.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_wildcard = fun addr =>
    addr == "0.0.0.0" || addr == "::" || addr == "[::]"
  in
  let is_loopback = fun addr =>
    addr == "::1" || std.string.is_match "^127\\." addr
  in
  let is_loopback_http = fun addr =>
    addr == "127.0.0.1" || addr == "::1"
  in
  let is_canonical_rid = fun rid =>
    std.is_string rid && std.string.is_match "^rad:z[1-9A-HJ-NP-Za-km-z]+$" rid
  in
  let is_ssh_public_key = fun v =>
    std.is_string v && std.string.is_match "^ssh-ed25519 [A-Za-z0-9+/]+=*( [^\\n\\r]+)?$" v
  in
  let has_duplicates = fun xs =>
    let unique_count =
      xs
      |> std.array.fold_left
        (fun acc item =>
          let k = std.to_string item in
          if std.record.has_field k acc then acc else std.record.insert k true acc
        )
        {}
      |> std.record.fields
      |> std.array.length
    in
    unique_count != std.array.length xs
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let LoopbackHttp = std.contract.from_predicate (fun v => std.is_string v && is_loopback_http v) in
  let CanonicalRid = std.contract.from_predicate is_canonical_rid in
  let SeedingDefault = [| 'block, 'allow |] in
  let RelayPolicy = [| 'always, 'auto, 'never |] in
  let SshPublicKey = std.contract.from_predicate is_ssh_public_key in
  let default_seed_repositories = [
    "rad:z2CpqLFpdP36fZXYUK5ZNWxMibpCo",
    "rad:z4JGYYW7WsesXUq7MXVdx16Fawu2f",
    "rad:z2oYsb9jGTyp68BKYhzpivY1eK58a",
    "rad:zL2ncTUeASVYwcoGkEXv9JKgGbAF",
    "rad:z3tAR4For7qw8ZirkJzoDw1VNDDLM",
    "rad:z2JQ8ihZZ6wraULQPzFWMh25B29rZ",
    "rad:z25ySMy8Hh3HpsxP5zcYoYgaMBi99",
    "rad:zG25DRmacxYQcXzZmLKj8tmgYbEG",
  ]
  in
  let default_private_seed_repositories = [
    "rad:z3t9ykR1HfG9UkyKoQQg5ikkzrTxg",
    "rad:z3xXXCQXCTquvAawh41YYs8yC8xmk",
    "rad:z3hRCegTsS8jpJVgxYfb9psEzxHpG",
    "rad:z2QJLUqyAZnnHPiZQ1BFjLsX9ush3",
  ]
  in
  let forbidden_secret_fields = [
    "private_key",
    "secret_key",
    "passphrase",
    "node_private_key",
    "signing_key",
  ]
  in
  let _validate_settings_impl = fun cfg _machine_name =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let port_suffix = ":%{std.to_string cfg.node_listen_port}" in
    let bad_ext =
      std.record.has_field "external_address" cfg
      && (
        cfg.external_address == ""
        || !(std.string.contains ":" cfg.external_address)
        || !(std.string.is_match ":%{std.to_string cfg.node_listen_port}$" cfg.external_address)
        || std.string.is_match "^https?://" cfg.external_address
      )
    in
    let bad_seed_rids = cfg.seed_repositories |> std.array.filter (fun r => !(is_canonical_rid r)) in
    let bad_priv_rids = cfg.private_seed_repositories |> std.array.filter (fun r => !(is_canonical_rid r)) in
    let bad_pin_rids = cfg.pinned_repositories |> std.array.filter (fun r => !(is_canonical_rid r)) in
    let overlap_priv =
      cfg.private_seed_repositories
      |> std.array.filter (fun r => std.array.elem r cfg.seed_repositories)
    in
    let unseeded_pins =
      cfg.pinned_repositories
      |> std.array.filter (fun r => !(std.array.elem r cfg.seed_repositories))
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "radicle-node rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if cfg.alias == "" then
      'Error { message = "radicle-node alias must not be empty" }
    else if is_wildcard cfg.node_listen_address then
      'Error { message = "radicle-node node_listen_address must not be a wildcard address" }
    else if is_loopback cfg.node_listen_address then
      'Error { message = "radicle-node node_listen_address must be peer-reachable, not loopback" }
    else if !(is_loopback_http cfg.http_listen_address) then
      'Error { message = "radicle-node http_listen_address must remain loopback-only (127.0.0.1 or ::1)" }
    else if cfg.node_listen_port == cfg.http_listen_port then
      'Error { message = "radicle-node node_listen_port and http_listen_port must be distinct" }
    else if std.record.has_field "node_firewall_interface" cfg && (cfg.node_firewall_interface == "" || cfg.node_firewall_interface == "lo") then
      'Error { message = "radicle-node node_firewall_interface must name a non-loopback interface" }
    else if bad_ext then
      'Error { message = "radicle-node external_address must be host%{port_suffix} without a URL scheme" }
    else if !(is_absolute_path cfg.state_dir) then
      'Error { message = "radicle-node state_dir must be an absolute path" }
    else if credentials.is_forbidden_secret_path cfg.private_key_path then
      'Error { message = "radicle-node private_key_path rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if !(credentials.is_valid_secret_path cfg.private_key_path) then
      'Error { message = "radicle-node private_key_path must be a valid absolute secret path" }
    else if !(std.record.has_field "public_key" cfg) && credentials.is_forbidden_secret_path cfg.public_key_path then
      'Error { message = "radicle-node public_key_path rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if !(std.record.has_field "public_key" cfg) && !(credentials.is_valid_secret_path cfg.public_key_path) then
      'Error { message = "radicle-node public_key_path must be a valid absolute secret path" }
    else if std.array.length bad_seed_rids > 0 then
      'Error { message = "radicle-node seed_repositories must contain only canonical rad:z repository IDs" }
    else if has_duplicates cfg.seed_repositories then
      'Error { message = "radicle-node seed_repositories must not contain duplicate repository IDs" }
    else if std.array.length bad_priv_rids > 0 then
      'Error { message = "radicle-node private_seed_repositories must contain only canonical rad:z repository IDs" }
    else if has_duplicates cfg.private_seed_repositories then
      'Error { message = "radicle-node private_seed_repositories must not contain duplicate repository IDs" }
    else if std.array.length overlap_priv > 0 then
      'Error { message = "radicle-node public and private seed repository sets must be disjoint" }
    else if std.array.length bad_pin_rids > 0 then
      'Error { message = "radicle-node pinned_repositories must contain only canonical rad:z repository IDs" }
    else if std.array.length unseeded_pins > 0 then
      'Error { message = "radicle-node pinned_repositories must be a subset of seed_repositories" }
    else
      'Ok
  in
  let policy_to_str = fun p => std.to_string p in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/radicle-node",
        description = "Native OnixOS selective Radicle seed node (radicle-node.service) with Ed25519 LoadCredential identity preservation, optional loopback radicle-httpd.service for Cloudflare Tunnel, and pure-Nushell seeding policy reconciliation.",
        categories = ["forge", "git", "radicle", "network"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/radicle-node; this module emits native OnixOS systemd-host radicle-node.service, optional radicle-httpd.service, config.json, pure-Nushell seeding reconciler, and TCP 8776 firewall rules.",
          },
        ],
      },
      packages = [
        "coreutils",
        "git",
        "nushell",
        "radicle-httpd",
        "radicle-node",
      ],
      roles.host = {
        user
          | doc "Static system user owning /var/lib/radicle and running radicle-node / radicle-httpd."
          | onix.UnixName
          | default
          = "radicle",
        group
          | doc "Static primary group owning /var/lib/radicle."
          | onix.UnixName
          | default
          = "radicle",
        state_dir
          | doc "Durable RAD_HOME / HOME directory preserving Radicle storage and node database."
          | AbsolutePath
          | default
          = "/var/lib/radicle",
        alias
          | doc "Public Radicle node alias written to config.json."
          | onix.NonEmptyString
          | default
          = "aspen1-radicle",
        expected_node_fingerprint
          | doc "Pinned SSH fingerprint of the persistent node identity for audit metadata."
          | onix.NonEmptyString
          | default
          = "SHA256:zwNJTV2uBfWYcFXeFJs+eAfatqahgK8KKe+4gdGkOSE",
        private_key_path
          | doc "Runtime path to the sops-decrypted Ed25519 node secret key passed into LoadCredential=dev.radicle.node.secret (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/radicle-node-radicle-forge-bootstrap/node-private-key",
        public_key_path
          | doc "Runtime path to the Ed25519 node public key mounted read-only at RAD_HOME/keys/radicle.pub (ignored if public_key is set; rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/radicle-node-radicle-forge-bootstrap/node-public-key",
        public_key
          | doc "Optional non-secret ssh-ed25519 public key string; when set, written to /etc/radicle/radicle.pub and bind-mounted into RAD_HOME/keys/radicle.pub."
          | SshPublicKey
          | optional,
        node_listen_address
          | doc "Explicit non-wildcard, non-loopback IP address for native Radicle peer traffic."
          | onix.NonEmptyString
          | default
          = "192.168.1.239",
        node_listen_port
          | doc "Native Radicle peer TCP port."
          | onix.Port
          | default
          = 8776,
        external_address
          | doc "Optional advertised Radicle host:port written to node.externalAddresses."
          | onix.NonEmptyString
          | optional,
        node_firewall_interface
          | doc "Optional interface scoping the allowed TCP node_listen_port firewall rule (e.g. enp191s0 or tailscale0)."
          | onix.NonEmptyString
          | optional,
        open_firewall
          | doc "Open TCP node_listen_port in the host firewall; never opens http_listen_port."
          | Bool
          | default
          = true,
        relay
          | doc "Radicle node relay policy ('always, 'auto, or 'never)."
          | std.enum.TagOrString
          | RelayPolicy
          | default
          = 'always,
        seeding_policy_default
          | doc "Default Radicle seeding policy ('block for selective least-authority seeding, or 'allow)."
          | std.enum.TagOrString
          | SeedingDefault
          | default
          = 'block,
        preferred_seeds
          | doc "Optional preferred seed addresses written to config.json."
          | Array onix.NonEmptyString
          | default
          = [],
        static_peers
          | doc "Optional static peer list (<nid>@<host>:<port>); sets peers.type = static when non-empty."
          | Array onix.NonEmptyString
          | default
          = [],
        seed_repositories
          | doc "Canonical public rad:z repository IDs admitted by the seeding policy reconciler."
          | Array CanonicalRid
          | default
          = default_seed_repositories,
        private_seed_repositories
          | doc "Canonical private rad:z repository IDs admitted only to native seeding."
          | Array CanonicalRid
          | default
          = default_private_seed_repositories,
        pinned_repositories
          | doc "Public rad:z repository IDs pinned in web explorer metadata."
          | Array CanonicalRid
          | default
          = [],
        extra_node_args
          | doc "Extra command-line arguments appended to radicle-node."
          | Array onix.NonEmptyString
          | default
          = [],
        httpd_enabled
          | doc "Enable the loopback-only read-only radicle-httpd.service gateway (e.g. for git.onix.computer Cloudflare Tunnel)."
          | Bool
          | default
          = true,
        http_listen_address
          | doc "Loopback-only address for radicle-httpd.service (strictly 127.0.0.1 or ::1)."
          | LoopbackHttp
          | default
          = "127.0.0.1",
        http_listen_port
          | doc "Loopback TCP port for radicle-httpd.service."
          | onix.Port
          | default
          = 8080,
        httpd_aliases
          | doc "Optional alias -> RID map passed as --alias <name> <rid> to radicle-httpd."
          | { _ : CanonicalRid }
          | default
          = {},
        extra_httpd_args
          | doc "Extra command-line arguments appended to radicle-httpd."
          | Array onix.NonEmptyString
          | default
          = [],
        reconcile_policy
          | doc "Install the periodic pure-Nushell seeding policy reconciler unit and timer."
          | Bool
          | default
          = true,
        rust_log
          | doc "RUST_LOG level for radicle-node and radicle-httpd."
          | onix.NonEmptyString
          | default
          = "info",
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
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let config_etc_path = "/etc/radicle/config.json" in
      let policy_etc_path = "/etc/radicle/seed-policy.json" in
      let reconcile_script_path = "/etc/radicle/radicle-policy-reconcile.nu" in
      let pubkey_etc_path = "/etc/radicle/radicle.pub" in
      let effective_public_key_path =
        if std.record.has_field "public_key" cfg then pubkey_etc_path else cfg.public_key_path
      in
      let node_config_base = {
        alias = cfg.alias,
        relay = policy_to_str cfg.relay,
        seedingPolicy = {
          default = policy_to_str cfg.seeding_policy_default,
        },
      }
      in
      let node_config_ext =
        if std.record.has_field "external_address" cfg then
          { externalAddresses = [cfg.external_address] }
        else
          {}
      in
      let node_config_peers =
        if std.array.length cfg.static_peers > 0 then
          {
            connect = cfg.static_peers,
            peers = { type = "static" },
          }
        else
          {}
      in
      let config_json =
        std.serialize 'Json {
          preferredSeeds = cfg.preferred_seeds,
          node = node_config_base & node_config_ext & node_config_peers,
          web = {
            pinned = {
              repositories = cfg.pinned_repositories,
            },
          },
        }
        ++ "\n"
      in
      let seed_policy_json =
        std.serialize 'Json {
          schema = "onix.radicle-seed-policy.v1",
          alias = cfg.alias,
          expected_node_fingerprint = cfg.expected_node_fingerprint,
          seeding_policy_default = policy_to_str cfg.seeding_policy_default,
          seed_repositories = cfg.seed_repositories,
          private_seed_repositories = cfg.private_seed_repositories,
          all_repositories = cfg.seed_repositories @ cfg.private_seed_repositories,
        }
        ++ "\n"
      in
      let reconcile_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Enforce the declarative Radicle seeding allowlist without POSIX shell or Python.
          let policy = (open %{nu_quote policy_etc_path})
          let rids = ($policy | get -o all_repositories | default [])
          for rid in $rids {
            let res = (^%{p."radicle-node"}/bin/rad seed --no-fetch --scope all $rid | complete)
            if $res.exit_code != 0 {
              if ($res.stderr | is-not-empty) { print -e $res.stderr }
              exit $res.exit_code
            }
          }
        "%
      in
      let is_socket_mode = cfg.credentials_mode == 'socket in
      let pubkey_from_socket =
        is_socket_mode && !(std.record.has_field "public_key" cfg) && credentials.is_artifact_path cfg.public_key_path
      in
      let bind_ro_paths =
        ["%{config_etc_path}:%{cfg.state_dir}/config.json"]
        @ (if pubkey_from_socket then [] else ["%{effective_public_key_path}:%{cfg.state_dir}/keys/radicle.pub"])
      in
      let common_hardening = {
        User = cfg.user,
        Group = cfg.group,
        WorkingDirectory = cfg.state_dir,
        StateDirectory = "radicle",
        StateDirectoryMode = "0700",
        UMask = "0077",
        CapabilityBoundingSet = "",
        AmbientCapabilities = "",
        LockPersonality = "true",
        NoNewPrivileges = "true",
        PrivateDevices = "true",
        PrivateTmp = "true",
        ProtectClock = "true",
        ProtectControlGroups = "true",
        ProtectHome = "true",
        ProtectHostname = "true",
        ProtectKernelLogs = "true",
        ProtectKernelModules = "true",
        ProtectKernelTunables = "true",
        ProtectSystem = "strict",
        RemoveIPC = "true",
        RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
        RestrictNamespaces = "true",
        RestrictRealtime = "true",
        RestrictSUIDSGID = "true",
        SystemCallArchitectures = "native",
        BindReadOnlyPaths = bind_ro_paths,
      }
      in
      let node_exec_args =
        [
          "%{p."radicle-node"}/bin/radicle-node",
          "--force",
          "--listen",
          shell_arg "%{cfg.node_listen_address}:%{std.to_string cfg.node_listen_port}",
        ]
        @ (cfg.extra_node_args |> std.array.map shell_arg)
      in
      let httpd_alias_args =
        cfg.httpd_aliases
        |> std.record.to_array
        |> std.array.sort (fun a b => std.string.compare a.field b.field)
        |> std.array.flat_map (fun entry => ["--alias", shell_arg entry.field, shell_arg entry.value])
      in
      let httpd_exec_args =
        [
          "%{p."radicle-httpd"}/bin/radicle-httpd",
          "--listen=%{cfg.http_listen_address}:%{std.to_string cfg.http_listen_port}",
        ]
        @ httpd_alias_args
        @ (cfg.extra_httpd_args |> std.array.map shell_arg)
      in
      let node_load_credentials =
        [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "dev.radicle.node.secret" cfg.private_key_path).directive]
        @ (
          if is_socket_mode && credentials.is_artifact_path cfg.public_key_path then
            [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "dev.radicle.node.public" cfg.public_key_path).directive]
          else
            []
        )
      in
      let node_unit = {
        "radicle-node.service" = {
          sections = {
            Unit =
              {
                Description = "Radicle selective seed node (%{cfg.alias})",
                Documentation = "man:radicle-node(1)",
              }
              & credentials.socket_unit_ordering cfg.credentials_mode ["network.target", "network-online.target"] ["network-online.target"],
            Service =
              common_hardening
              & {
                Type = "simple",
                KillMode = "process",
                LoadCredential = node_load_credentials,
                Environment = [
                  "HOME=%{cfg.state_dir}",
                  "RAD_HOME=%{cfg.state_dir}",
                  "RUST_LOG=%{cfg.rust_log}",
                  "PATH=%{p.git}/bin:%{p."radicle-node"}/bin:%{p.coreutils}/bin",
                ],
                ExecStart = std.string.join " " node_exec_args,
                Restart = "on-failure",
                RestartSec = "30",
                ReadWritePaths = [cfg.state_dir],
              },
          },
          wanted_by = ["multi-user.target"],
        },
      }
      in
      let httpd_unit =
        if cfg.httpd_enabled then
          {
            "radicle-httpd.service" = {
              sections = {
                Unit = {
                  Description = "Radicle read-only loopback HTTP gateway (%{cfg.alias})",
                  Documentation = "man:radicle-httpd(1)",
                  After = ["network-online.target", "radicle-node.service"],
                  Wants = ["network-online.target", "radicle-node.service"],
                },
                Service =
                  common_hardening
                  & {
                    Type = "simple",
                    KillMode = "process",
                    Environment = [
                      "HOME=%{cfg.state_dir}",
                      "RAD_HOME=%{cfg.state_dir}",
                      "RUST_LOG=%{cfg.rust_log}",
                      "PATH=%{p.git}/bin:%{p."radicle-httpd"}/bin:%{p.coreutils}/bin",
                    ],
                    ExecStart = std.string.join " " httpd_exec_args,
                    Restart = "on-failure",
                    RestartSec = "10",
                    ReadWritePaths = [cfg.state_dir],
                  },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let reconcile_units =
        if cfg.reconcile_policy then
          {
            "radicle-policy-reconcile.service" = {
              sections = {
                Unit = {
                  Description = "Reconcile declarative Onix Radicle seeding policy",
                  After = ["radicle-node.service"],
                  Requires = ["radicle-node.service"],
                },
                Service =
                  common_hardening
                  & {
                    Type = "oneshot",
                    PrivateNetwork = "true",
                    RestrictAddressFamilies | force = ["AF_UNIX"],
                    SocketBindDeny = "any",
                    InaccessiblePaths = ["/run/secrets"],
                    Environment = [
                      "HOME=%{cfg.state_dir}",
                      "RAD_HOME=%{cfg.state_dir}",
                    ],
                    ExecStart = "%{p.nushell}/bin/nu --no-config-file %{reconcile_script_path}",
                    ReadWritePaths = [cfg.state_dir],
                  },
              },
              wanted_by = ["multi-user.target"],
            },
            "radicle-policy-reconcile.timer" = {
              sections = {
                Unit = {
                  Description = "Periodically enforce declarative Onix Radicle seeding policy",
                },
                Timer = {
                  OnBootSec = "2m",
                  OnUnitActiveSec = "5m",
                  Persistent = "true",
                  RandomizedDelaySec = "30s",
                  Unit = "radicle-policy-reconcile.service",
                },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in
      let pubkey_file =
        if std.record.has_field "public_key" cfg then
          {
            "radicle/radicle.pub" = {
              text = "%{cfg.public_key}\n",
              mode = "0444",
            },
          }
        else
          {}
      in
      let firewall_out =
        if !cfg.open_firewall then
          {}
        else if std.record.has_field "node_firewall_interface" cfg then
          {
            interfaces."%{cfg.node_firewall_interface}" = {
              allowed_tcp_ports = [cfg.node_listen_port],
              allowed_udp_ports = [],
            },
          }
        else
          {
            allowed_tcp_ports = [cfg.node_listen_port],
            allowed_udp_ports = [],
          }
      in
      let artifact_specs =
        [{ path = cfg.private_key_path, secret = true }]
        @ (
          if !(std.record.has_field "public_key" cfg) then
            [{ path = cfg.public_key_path, secret = false }]
          else
            []
        )
      in
      {
        output =
          {
            host = {
              packages =
                [p."radicle-node", p.git, p.nushell]
                @ (if cfg.httpd_enabled then [p."radicle-httpd"] else []),
              users."%{cfg.user}" = {
                group = cfg.group,
                home = cfg.state_dir,
                description = "Radicle seed node daemon",
              },
              groups."%{cfg.group}" = {},
              tmpfiles = [
                "d %{cfg.state_dir} 0700 %{cfg.user} %{cfg.group} -",
                "d %{cfg.state_dir}/keys 0700 %{cfg.user} %{cfg.group} -",
              ],
              files =
                {
                  "radicle/config.json".text = config_json,
                  "radicle/seed-policy.json".text = seed_policy_json,
                  "radicle/radicle-policy-reconcile.nu" = {
                    text = reconcile_script,
                    mode = "0755",
                  },
                }
                & pubkey_file,
              units = node_unit & httpd_unit & reconcile_units,
              firewall = firewall_out,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        git = "/nix/store/00000000000000000000000000000000-git",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        "radicle-httpd" = "/nix/store/00000000000000000000000000000000-radicle-httpd",
        "radicle-node" = "/nix/store/00000000000000000000000000000000-radicle-node",
      }
      in
      let run_output = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "radicle-node",
              role_name = 'host,
              instance_name = "radicle-node",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun overrides => (run_output overrides).host | onix.host.HostOutput in
      let aspen1_out = run_output {
        node_listen_address | force = "192.168.1.239",
        external_address = "192.168.1.239:8776",
        node_firewall_interface = "enp191s0",
      }
      in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let no_httpd = run { httpd_enabled | force = false, reconcile_policy | force = false } in
      let cfg_json = std.deserialize 'Json aspen1.files."radicle/config.json".text in
      let node_unit = aspen1.units."radicle-node.service" in
      let httpd_unit = aspen1.units."radicle-httpd.service" in
      let reconcile_nu = aspen1.files."radicle/radicle-policy-reconcile.nu".text in
      let plain_cfg = {
        user = "radicle",
        group = "radicle",
        state_dir = "/var/lib/radicle",
        alias = "aspen1-radicle",
        expected_node_fingerprint = "SHA256:zwNJTV2uBfWYcFXeFJs+eAfatqahgK8KKe+4gdGkOSE",
        private_key_path = "/run/artifacts/radicle-node-radicle-forge-bootstrap/node-private-key",
        public_key_path = "/run/artifacts/radicle-node-radicle-forge-bootstrap/node-public-key",
        node_listen_address = "192.168.1.239",
        node_listen_port = 8776,
        open_firewall = true,
        relay = 'always,
        seeding_policy_default = 'block,
        preferred_seeds = [],
        static_peers = [],
        seed_repositories = default_seed_repositories,
        private_seed_repositories = default_private_seed_repositories,
        pinned_repositories = [],
        extra_node_args = [],
        httpd_enabled = true,
        http_listen_address = "127.0.0.1",
        http_listen_port = 8080,
        httpd_aliases = {},
        extra_httpd_args = [],
        reconcile_policy = true,
        rust_log = "info",
      }
      in
      [
        # Positive: radicle-node.service + config.json + static user
        aspen1.users.radicle.group == "radicle",
        aspen1.users.radicle.home == "/var/lib/radicle",
        cfg_json.node.alias == "aspen1-radicle",
        cfg_json.node.relay == "always",
        cfg_json.node.seedingPolicy.default == "block",
        cfg_json.node.externalAddresses == ["192.168.1.239:8776"],
        node_unit.wanted_by == ["multi-user.target"],
        node_unit.sections.Service.User == "radicle",
        node_unit.sections.Service.Group == "radicle",
        node_unit.sections.Service.LoadCredential
        == ["dev.radicle.node.secret:/run/artifacts/radicle-node-radicle-forge-bootstrap/node-private-key"],
        aspen1_out.artifacts."radicle-node-radicle-forge-bootstrap".files."node-private-key".secret,
        !(aspen1_out.artifacts."radicle-node-radicle-forge-bootstrap".files."node-public-key".secret),
        credentials.assert_no_dangling_credentials aspen1_out,
        std.array.elem "RAD_HOME=/var/lib/radicle" node_unit.sections.Service.Environment,
        std.string.contains "/bin/radicle-node --force --listen 192.168.1.239:8776" node_unit.sections.Service.ExecStart,
        aspen1.firewall.interfaces.enp191s0.allowed_tcp_ports == [8776],

        # Positive: loopback radicle-httpd.service & pure-Nushell reconciler
        httpd_unit.wanted_by == ["multi-user.target"],
        std.string.contains "/bin/radicle-httpd --listen=127.0.0.1:8080" httpd_unit.sections.Service.ExecStart,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" reconcile_nu,
        std.string.contains "rad seed --no-fetch --scope all $rid" reconcile_nu,
        !(std.string.contains "/bin/sh" reconcile_nu),
        !(std.string.contains "/bin/bash" reconcile_nu),
        std.record.has_field "radicle-policy-reconcile.service" aspen1.units,
        std.record.has_field "radicle-policy-reconcile.timer" aspen1.units,

        # Positive: httpd_enabled = false omits radicle-httpd.service
        !(std.record.has_field "radicle-httpd.service" no_httpd.units),
        !(std.record.has_field "radicle-policy-reconcile.service" no_httpd.units),
        no_httpd.firewall.allowed_tcp_ports == [8776],

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key = "inline-forbidden" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { node_listen_address | force = "0.0.0.0" }) "aspen1")
          "wildcard",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { node_listen_address | force = "127.0.0.1" }) "aspen1")
          "not loopback",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { http_listen_address | force = "0.0.0.0" }) "aspen1")
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { http_listen_port | force = 8776 }) "aspen1")
          "must be distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { external_address = "https://git.onix.computer:8776" }) "aspen1")
          "without a URL scheme",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { node_firewall_interface = "lo" }) "aspen1")
          "non-loopback interface",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key_path | force = "/run/secrets/vars/radicle-node/node-private-key" }) "aspen1")
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
