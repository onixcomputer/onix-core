# Mantle CAS/Rust builder fleet executor on OnixOS systemd-host: durable store
# and CAS directories under /var/lib/kiln-mantle, declarative fleet topology
# manifests under /etc/kiln/mantle-*.json, the bounded Unix-socket Rust
# compiler cache daemon (`mantle-rust-cache.service`), the Tailscale-only
# HTTP CAS server (`mantle-cas-http.service`, TCP :7780 on tailscale0), and
# `kiln-ship-smoke`.
#
# Parity target: modules/mantle-fleet/default.nix.
fun onix =>
  let is_private_bind_address = fun address =>
    address == "127.0.0.1"
    || std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}$" address
    || std.string.is_match "^192\\.168\\.[0-9]{1,3}\\.[0-9]{1,3}$" address
    || std.string.is_match "^10\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}$" address
    || std.string.is_match "^172\\.(1[6-9]|2[0-9]|3[01])\\.[0-9]{1,3}\\.[0-9]{1,3}$" address
  in
  let PrivateBindAddress =
    std.contract.from_predicate (fun v =>
      std.is_string v && is_private_bind_address v && v != "0.0.0.0"
    )
  in
  let LowerHex64 =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
    )
  in
  let AbsolutePath =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
    )
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let CasPeer = {
    host | onix.NonEmptyString,
    address | onix.NonEmptyString,
    transport | onix.NonEmptyString,
    cache_endpoint | onix.NonEmptyString,
    iroh_port | onix.Port | optional,
    role | onix.NonEmptyString,
    capabilities | Array onix.NonEmptyString,
  }
  in
  let Builder = {
    host | onix.NonEmptyString,
    address | onix.NonEmptyString,
    role | onix.NonEmptyString,
  }
  in
  let Project = {
    name | onix.NonEmptyString,
    path | AbsolutePath,
  }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/mantle-fleet",
        description = "Mantle CAS/Rust builder fleet executor: mantle-rust-cache Unix-socket daemon, Tailscale-only mantle-cas-http (:7780), fleet topology manifests, and kiln-ship-smoke.",
        categories = ["build", "cache", "mantle"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/mantle-fleet/default.nix; this module emits the matching native OnixOS systemd-host units, manifests, and tailscale0 firewall rule.",
          },
        ],
      },
      packages = [
        "bubblewrap",
        "curl",
        "fuse3",
        "mantle-bin",
        "nushell",
      ],
      roles.host = {
        user
          | doc "Account owning /var/lib/kiln-mantle and running mantle-rust-cache and mantle-cas-http."
          | onix.UnixName
          | default
          = "brittonr",
        group
          | doc "Primary group owning /var/lib/kiln-mantle."
          | onix.UnixName
          | default
          = "brittonr",
        uid
          | doc "Numeric UID allowed to connect to the mantle-rust-cache Unix socket."
          | std.number.Nat
          | default
          = 1555,
        home
          | doc "Home directory used for readable_roots and default enrolled project paths."
          | AbsolutePath
          | default
          = "/home/brittonr",
        state_root
          | doc "Root directory for Mantle store, CAS, bundles, receipts, and scratch work."
          | AbsolutePath
          | default
          = "/var/lib/kiln-mantle",
        store_prefix
          | doc "Canonical Mantle store prefix (must stay /mantle/store for cross-host CAS equivalence)."
          | std.contract.from_predicate (fun v => v == "/mantle/store")
          | default
          = "/mantle/store",
        cas_http_enable
          | doc "Enable the Tailscale-only mantle-cas-http.service listener."
          | Bool
          | default
          = true,
        cas_bind_address
          | doc "Loopback (127.0.0.1) bind address for local mantle-cas-http.service health/metrics/CLI."
          | PrivateBindAddress
          | default
          = "127.0.0.1",
        cas_iroh_bind_address
          | doc "Direct RFC1918 LAN or loopback bind address for Ed25519-pinned Iroh QUIC CAS listener."
          | PrivateBindAddress
          | default
          = "192.168.1.130",
        cas_iroh_interface
          | doc "Physical LAN interface opening UDP cas_iroh_port (zero Tailscale dependency)."
          | onix.NonEmptyString
          | default
          = "enp191s0",
        cas_port
          | doc "Loopback TCP port for local mantle-cas-http.service health/metrics/CLI."
          | onix.Port
          | default
          = 7780,
        cas_iroh_port
          | doc "UDP port for mantle-cas-http.service Iroh QUIC /onix/mantle-cas/1 listener (opened on cas_iroh_interface)."
          | onix.Port
          | default
          = 7781,
        max_concurrency
          | doc "Maximum concurrent rustc invocations served by mantle-rust-cache."
          | onix.PositiveInteger
          | default
          = 8,
        sandbox_program_blake3
          | doc "64-hex BLAKE3 digest of the pinned bubblewrap binary (bwrap) bound into mantle-rust-cache-policy.json."
          | LowerHex64
          | default
          = "4ec483e1a4b12376f4bae64f4d28099bf931c05d41865e5cda9ea5c49aa37757",
        cas_peers
          | doc "Declarative Iroh-only direct LAN CAS peers written to /etc/kiln/mantle-cas-peers.json."
          | Array CasPeer
          | std.contract.from_predicate (fun xs => std.array.length xs > 0)
          | default
          = [
            {
              host = "britton-desktop",
              address = "192.168.1.252",
              transport = "iroh-only",
              cache_endpoint = "iroh://28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
              iroh_port = 7781,
              role = "coordinator+builder",
              capabilities = ["x86_64-linux", "mantle-cas", "rust-cache", "kvm"],
            },
            {
              host = "aspen3",
              address = "192.168.1.132",
              transport = "iroh-only",
              cache_endpoint = "iroh://0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71",
              iroh_port = 7781,
              role = "builder",
              capabilities = ["x86_64-linux", "mantle-cas", "rust-cache"],
            },
            {
              host = "aspen1",
              address = "192.168.1.239",
              transport = "iroh-only",
              cache_endpoint = "iroh://9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4",
              iroh_port = 7781,
              role = "builder",
              capabilities = ["x86_64-linux", "mantle-cas", "rust-cache"],
            },
            {
              host = "aspen2",
              address = "192.168.1.130",
              transport = "iroh-only",
              cache_endpoint = "iroh://666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17",
              iroh_port = 7781,
              role = "builder",
              capabilities = ["x86_64-linux", "mantle-cas", "rust-cache"],
            },
            {
              host = "britton-mac-pro",
              address = "100.106.23.67",
              transport = "iroh-only",
              cache_endpoint = "iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
              iroh_port = 7781,
              role = "builder",
              capabilities = ["aarch64-linux", "mantle-cas", "rust-cache"],
            },
          ],
        builders
          | doc "Declarative fleet builders written to /etc/kiln/mantle-builders.json."
          | Array Builder
          | default
          = [
            {
              host = "britton-desktop",
              address = "192.168.1.252",
              role = "coordinator+builder",
            },
            {
              host = "aspen3",
              address = "192.168.1.132",
              role = "builder",
            },
            {
              host = "aspen1",
              address = "192.168.1.239",
              role = "builder",
            },
            {
              host = "aspen2",
              address = "192.168.1.130",
              role = "builder",
            },
            {
              host = "britton-mac-pro",
              address = "100.106.23.67",
              role = "builder",
            },
          ],
        projects
          | doc "Enrolled Rust projects written to /etc/kiln/mantle-projects.json."
          | Array Project
          | default
          = [
            { name = "kiln", path = "/home/brittonr/git/OnixResearch/kiln" },
            { name = "mantle", path = "/home/brittonr/git/OnixResearch/mantle" },
            { name = "bounded-exec", path = "/home/brittonr/git/OnixResearch/bounded-exec" },
            { name = "cap-root", path = "/home/brittonr/git/OnixResearch/cap-root" },
          ],
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let port_str = std.to_string cfg.cas_port in
      let iroh_port_str = std.to_string cfg.cas_iroh_port in
      let host_name = args.machine_name in
      let store_dir = "%{cfg.state_root}/store" in
      let cas_dir = "%{cfg.state_root}/cas" in
      let bundles_dir = "%{cfg.state_root}/bundles" in
      let state_dir = "%{cfg.state_root}/state" in
      let rust_cache_state_dir = "%{cfg.state_root}/rust-cache-state" in
      let rust_cache_receipts_dir = "%{cfg.state_root}/rust-cache-receipts" in
      let work_dir = "%{cfg.state_root}/work" in
      let kiln_ship_runtime_dir = "/run/kiln-ship" in
      let kiln_ship_active_dir = "%{kiln_ship_runtime_dir}/active" in
      let runtime_dir_name = "mantle-rust-cache" in
      let runtime_dir = "/run/%{runtime_dir_name}" in
      let cache_socket_path = "%{runtime_dir}/daemon.sock" in
      let builders_file = "/etc/kiln/mantle-builders.json" in
      let cas_peers_file = "/etc/kiln/mantle-cas-peers.json" in
      let projects_file = "/etc/kiln/mantle-projects.json" in
      let policy_file = "/etc/kiln/mantle-rust-cache-policy.json" in
      let cas_peers_json =
        std.serialize 'Json {
          schema = "kiln.mantle-cas-peers.v1",
          transport = "iroh-only",
          store_prefix = cfg.store_prefix,
          peers = cfg.cas_peers,
        }
        ++ "\n"
      in
      let builders_json =
        std.serialize 'Json {
          schema = "kiln.mantle-builders.v1",
          builders = cfg.builders,
        }
        ++ "\n"
      in
      let projects_json =
        std.serialize 'Json {
          schema = "kiln.mantle-projects.v1",
          projects = cfg.projects,
        }
        ++ "\n"
      in
      let shared_endpoint = "http://%{cfg.cas_bind_address}:%{port_str}" in
      let shared_source_id =
        if shared_endpoint == "http://127.0.0.1:7780" then
          "mantle-rust-source://blake3/3bb60c72c5c1a3ea54864cb56a7952f827fd309794b901886cc2d1dad9343e92"
        else
          std.fail_with "mantle-fleet: custom cas_bind_address/cas_port '%{shared_endpoint}' requires a matching precomputed source_id"
      in
      let strip_iroh_prefix = fun ep =>
        if std.string.is_match "^iroh://[0-9a-f]{64}$" ep then
          std.string.replace "iroh://" "" ep
        else
          std.fail_with "mantle-fleet: cas_peer cache_endpoint must match iroh://<64-hex>"
      in
      let shared_trusted_keys =
        cfg.cas_peers
        |> std.array.map (fun peer => {
          signer_name = peer.host,
          verifier_key_hex = strip_iroh_prefix peer.cache_endpoint,
        })
        |> std.array.sort (fun a b => std.string.compare a.signer_name b.signer_name)
      in
      let policy_json =
        std.serialize 'Json {
          schema = "mantle-rustc-wrapper-policy-v1",
          policy_id = "kiln-fleet-local-v1",
          cache_mode = if cfg.cas_http_enable then "shared-read-write" else "local-read-write",
          failure_mode = "fail-open",
          socket_path = cache_socket_path,
          allowed_peer_uids = [cfg.uid],
          readable_roots = ["%{cfg.home}/git", "/nix/store"] |> std.array.sort std.string.compare,
          writable_roots = ["/tmp", work_dir] |> std.array.sort std.string.compare,
          allowed_environment = ["CARGO_CFG_TARGET_ARCH", "PATH"],
          effects = {
            filesystem = "declared-roots",
            network = "deny",
            clock = "allow",
            randomness = "allow",
          },
          limits = {
            elapsed_millis = 300000,
            stdout_bytes = 1048576,
            stderr_bytes = 1048576,
            artifact_bytes = 8589934592,
          },
          max_request_bytes = 8388608,
          max_response_bytes = 8388608,
          max_concurrency = cfg.max_concurrency,
          sandbox_program = "%{p.bubblewrap}/bin/bwrap",
          sandbox_program_blake3 = cfg.sandbox_program_blake3,
          result_sources =
            if cfg.cas_http_enable then
              [
                {
                  priority = 1,
                  source_id = shared_source_id,
                  kind = "http",
                  endpoint = shared_endpoint,
                },
              ]
            else
              [],
          shared_trust_policy =
            if cfg.cas_http_enable then
              {
                schema = "mantle-shared-rust-unit-trust-policy-v1",
                policy_id = "aspen-fleet-rust-trust-v1",
                accepted_producer_policy_ids = ["kiln-fleet-local-v1"],
                trusted_keys = shared_trusted_keys,
              }
            else
              null,
          publication =
            if cfg.cas_http_enable then
              {
                enabled = true,
                source_id = shared_source_id,
                signer_name = host_name,
                signing_key_path = "%{cas_dir}/iroh-secret.key",
              }
            else
              {
                enabled = false,
                source_id = null,
                signer_name = null,
                signing_key_path = null,
              },
          local_reads_enabled = true,
          local_writes_enabled = true,
          shared_reads_enabled = cfg.cas_http_enable,
          shared_writes_enabled = cfg.cas_http_enable,
          redact_environment_values = true,
        }
        ++ "\n"
      in
      let env_vars = {
        KILN_MANTLE_STORE = store_dir,
        KILN_MANTLE_STATE = state_dir,
        KILN_MANTLE_STORE_PREFIX = cfg.store_prefix,
        KILN_MANTLE_BUILDERS_FILE = builders_file,
        KILN_MANTLE_CAS_PEERS_FILE = cas_peers_file,
        KILN_MANTLE_PROJECTS_FILE = projects_file,
        KILN_MANTLE_RUST_CACHE_SOCKET = cache_socket_path,
        KILN_SHIP_BUNDLE_DIR = bundles_dir,
        KILN_SHIP_ACTIVE_DIR = kiln_ship_active_dir,
      }
      in
      let fish_env_lines =
        env_vars
        |> std.record.to_array
        |> std.array.map (fun entry => "set -gx %{entry.field} %{shell_arg entry.value}")
        |> std.string.join "\n"
      in
      let smoke_script =
        m%"
          #!%{p.nushell}/bin/nu
          let health_url = "http://%{cfg.cas_bind_address}:%{port_str}/v1/cas/health"
          let bundles_dir = "%{bundles_dir}"
          let cas_dir = "%{cas_dir}"
          let peers_file = "%{cas_peers_file}"

          if not ($bundles_dir | path exists) or (($bundles_dir | path type) != "dir") {
            print -e $"FAIL kiln-ship-smoke missing bundles dir: ($bundles_dir)"
            exit 1
          }
          if not ($cas_dir | path exists) or (($cas_dir | path type) != "dir") {
            print -e $"FAIL kiln-ship-smoke missing cas dir: ($cas_dir)"
            exit 1
          }
          if not ($peers_file | path exists) or (($peers_file | path type) != "file") {
            print -e $"FAIL kiln-ship-smoke missing peers file: ($peers_file)"
            exit 1
          }
          let peers = (try { open $peers_file } catch { {} })
          if ($peers | get -o schema | default "") != "kiln.mantle-cas-peers.v1" or (($peers | get -o peers | default [] | length) == 0) {
            print -e $"FAIL kiln-ship-smoke invalid peers file: ($peers_file)"
            exit 1
          }
          let probe = (^%{p.curl}/bin/curl -fsS --max-time 5 $health_url | complete)
          if $probe.exit_code != 0 {
            print -e $"FAIL kiln-ship-smoke cas-http health probe failed: ($health_url)"
            exit 1
          }
          print "OK   kiln-ship-smoke cas-http + bundles ready"
        "%
      in
      let cas_unit =
        if cfg.cas_http_enable then
          {
            "mantle-cas-http.service" = {
              sections = {
                Unit = {
                  Description = "Mantle zero-Tailscale Iroh QUIC + loopback HTTP CAS service",
                  After = ["local-fs.target", "network-online.target"],
                  Wants = "network-online.target",
                },
                Service = {
                  Type = "simple",
                  User = cfg.user,
                  Group = cfg.group,
                  ExecStart = "%{p."mantle-bin"}/bin/mantle rust-cache cas-serve --bind %{cfg.cas_bind_address}:%{port_str} --store %{cas_dir} --iroh-bind %{cfg.cas_iroh_bind_address}:%{iroh_port_str} --iroh-secret-key %{cas_dir}/iroh-secret.key --peers %{cas_peers_file} --host %{host_name}",
                  Restart = "on-failure",
                  RestartSec = "5",
                  TimeoutStopSec = "30",
                  KillSignal = "SIGTERM",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  RestrictAddressFamilies = ["AF_INET", "AF_INET6"],
                  ProtectSystem = "strict",
                  ReadWritePaths = [cas_dir],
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
          packages = [p."mantle-bin", p.bubblewrap, p.fuse3],
          wrappers.fusermount3 = {
            source = "%{p.fuse3}/bin/fusermount3",
            setuid = true,
            group = "root",
            permissions = "u+rwx,g+rx,o+rx",
          },
          environment = env_vars,
          tmpfiles = [
            "d %{cfg.state_root} 0755 %{cfg.user} %{cfg.group} -",
            "d %{store_dir} 0755 %{cfg.user} %{cfg.group} -",
            "d %{cas_dir} 0755 %{cfg.user} %{cfg.group} -",
            "d %{bundles_dir} 0755 %{cfg.user} %{cfg.group} -",
            "d %{state_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{rust_cache_state_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{rust_cache_receipts_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{work_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{runtime_dir} 0700 %{cfg.user} %{cfg.group} -",
            "d %{kiln_ship_runtime_dir} 0755 %{cfg.user} %{cfg.group} -",
          ],
          files = {
            "kiln/mantle-cas-peers.json".text = cas_peers_json,
            "kiln/mantle-builders.json".text = builders_json,
            "kiln/mantle-projects.json".text = projects_json,
            "kiln/mantle-rust-cache-policy.json".text = policy_json,
            "kiln/kiln-ship-smoke.nu" = {
              text = smoke_script,
              mode = "0755",
            },
            "fish/conf.d/onixos-mantle-fleet.fish".text =
              "# Fish does not read /etc/profile; export Mantle fleet environment variables.\n"
              ++ fish_env_lines
              ++ "\n",
          },
          wrappers."kiln-ship-smoke" = {
            source_file = "kiln/kiln-ship-smoke.nu",
            setuid = false,
          },
          units =
            {
              "mantle-rust-cache.service" = {
                sections = {
                  Unit =
                    {
                      Description = "Mantle bounded Rust compiler cache daemon",
                      After =
                        if cfg.cas_http_enable then
                          ["local-fs.target", "mantle-cas-http.service"]
                        else
                          ["local-fs.target"],
                    }
                    & (
                      if cfg.cas_http_enable then
                        { Wants = ["mantle-cas-http.service"] }
                      else
                        {}
                    ),
                  Service = {
                    Type = "simple",
                    User = cfg.user,
                    Group = cfg.group,
                    RuntimeDirectory = runtime_dir_name,
                    RuntimeDirectoryMode = "0700",
                    ExecStart = "%{p."mantle-bin"}/bin/mantle --state-dir %{rust_cache_state_dir} --store %{store_dir} rust-cache serve --policy /run/current-system%{policy_file} --receipt-dir %{rust_cache_receipts_dir}",
                    Restart = "on-failure",
                    RestartSec = "5",
                    TimeoutStopSec = "30",
                    KillSignal = "SIGTERM",
                    UMask = "0077",
                    NoNewPrivileges = "true",
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                    RestrictAddressFamilies = ["AF_UNIX", "AF_INET"],
                    ProtectSystem = "strict",
                    ReadWritePaths = [
                      store_dir,
                      rust_cache_state_dir,
                      rust_cache_receipts_dir,
                      work_dir,
                      runtime_dir,
                    ],
                  },
                },
                wanted_by = ["multi-user.target"],
              },
            }
            & cas_unit,
          firewall.interfaces."%{cfg.cas_iroh_interface}" = {
            allowed_tcp_ports =
              if cfg.cas_http_enable && cfg.cas_bind_address != "127.0.0.1" then
                [cfg.cas_port]
              else
                [],
            allowed_udp_ports =
              if cfg.cas_http_enable then
                [cfg.cas_iroh_port]
              else
                [],
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "mantle-fleet",
              role_name = 'host,
              instance_name = "mantle-fleet",
              machine_name = "aspen2",
              settings = defaults & overrides,
              packages = {
                bubblewrap = "/nix/store/00000000000000000000000000000000-bubblewrap",
                curl = "/nix/store/00000000000000000000000000000000-curl",
                fuse3 = "/nix/store/00000000000000000000000000000000-fuse3",
                "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
                nushell = "/nix/store/00000000000000000000000000000000-nushell",
              },
            }
          )
        ).output.host
      in
      let sample = run {} in
      let loopback = run { cas_bind_address = "127.0.0.1" } in
      let disabled = run { cas_http_enable = false } in
      let sample_policy = std.deserialize 'Json sample.files."kiln/mantle-rust-cache-policy.json".text in
      let disabled_policy = std.deserialize 'Json disabled.files."kiln/mantle-rust-cache-policy.json".text in
      let expected_source_id = "mantle-rust-source://blake3/3bb60c72c5c1a3ea54864cb56a7952f827fd309794b901886cc2d1dad9343e92" in
      [
        sample.packages
        == [
          "/nix/store/00000000000000000000000000000000-mantle-bin",
          "/nix/store/00000000000000000000000000000000-bubblewrap",
          "/nix/store/00000000000000000000000000000000-fuse3",
        ],
        sample.wrappers.fusermount3.setuid
        && sample.wrappers.fusermount3.source == "/nix/store/00000000000000000000000000000000-fuse3/bin/fusermount3",
        sample.environment.KILN_MANTLE_STORE_PREFIX == "/mantle/store",
        sample.environment.KILN_MANTLE_RUST_CACHE_SOCKET == "/run/mantle-rust-cache/daemon.sock",
        std.string.contains "\"kiln.mantle-cas-peers.v1\"" sample.files."kiln/mantle-cas-peers.json".text,
        std.string.contains "\"iroh://666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17\"" sample.files."kiln/mantle-cas-peers.json".text,
        std.string.contains "\"iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47\"" sample.files."kiln/mantle-cas-peers.json".text,
        std.string.contains "\"britton-mac-pro\"" sample.files."kiln/mantle-builders.json".text,
        std.string.contains "\"kiln.mantle-builders.v1\"" sample.files."kiln/mantle-builders.json".text,
        std.string.contains "\"kiln.mantle-projects.v1\"" sample.files."kiln/mantle-projects.json".text,
        sample_policy.schema == "mantle-rustc-wrapper-policy-v1",
        sample_policy.policy_id == "kiln-fleet-local-v1",
        sample_policy.cache_mode == "shared-read-write",
        sample_policy.local_reads_enabled == true,
        sample_policy.local_writes_enabled == true,
        sample_policy.shared_reads_enabled == true,
        sample_policy.shared_writes_enabled == true,
        sample_policy.result_sources
        == [
          {
            priority = 1,
            source_id = expected_source_id,
            kind = "http",
            endpoint = "http://127.0.0.1:7780",
          },
        ],
        sample_policy.publication
        == {
          enabled = true,
          source_id = expected_source_id,
          signer_name = "aspen2",
          signing_key_path = "/var/lib/kiln-mantle/cas/iroh-secret.key",
        },
        sample_policy.shared_trust_policy
        == {
          schema = "mantle-shared-rust-unit-trust-policy-v1",
          policy_id = "aspen-fleet-rust-trust-v1",
          accepted_producer_policy_ids = ["kiln-fleet-local-v1"],
          trusted_keys = [
            { signer_name = "aspen1", verifier_key_hex = "9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4" },
            { signer_name = "aspen2", verifier_key_hex = "666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17" },
            { signer_name = "aspen3", verifier_key_hex = "0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71" },
            { signer_name = "britton-desktop", verifier_key_hex = "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398" },
            { signer_name = "britton-mac-pro", verifier_key_hex = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47" },
          ],
        },
        disabled_policy.cache_mode == "local-read-write",
        disabled_policy.shared_reads_enabled == false,
        disabled_policy.shared_writes_enabled == false,
        disabled_policy.result_sources == [],
        disabled_policy.shared_trust_policy == null,
        disabled_policy.publication.enabled == false,
        std.string.contains "/nix/store/00000000000000000000000000000000-bubblewrap/bin/bwrap" sample.files."kiln/mantle-rust-cache-policy.json".text,
        std.string.contains "--bind 127.0.0.1:7780 --store /var/lib/kiln-mantle/cas --iroh-bind 192.168.1.130:7781" sample.units."mantle-cas-http.service".sections.Service.ExecStart,
        sample.units."mantle-cas-http.service".wanted_by == ["multi-user.target"],
        std.string.contains "rust-cache serve --policy /run/current-system/etc/kiln/mantle-rust-cache-policy.json" sample.units."mantle-rust-cache.service".sections.Service.ExecStart,
        sample.units."mantle-rust-cache.service".sections.Unit.After == ["local-fs.target", "mantle-cas-http.service"],
        sample.units."mantle-rust-cache.service".sections.Unit.Wants == ["mantle-cas-http.service"],
        sample.units."mantle-rust-cache.service".sections.Service.RestrictAddressFamilies == ["AF_UNIX", "AF_INET"],
        sample.units."mantle-rust-cache.service".wanted_by == ["multi-user.target"],
        sample.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        sample.firewall.interfaces.enp191s0.allowed_udp_ports == [7781],
        loopback.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        !(std.record.has_field "mantle-cas-http.service" disabled.units),
        disabled.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        disabled.firewall.interfaces.enp191s0.allowed_udp_ports == [],
        is_private_bind_address "100.82.25.30",
        is_private_bind_address "127.0.0.1",
        is_private_bind_address "192.168.1.130",
        !(is_private_bind_address "0.0.0.0"),
        !(is_private_bind_address "8.8.8.8"),
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
