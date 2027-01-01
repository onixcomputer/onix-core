# Mantle CAS/Rust builder fleet executor on OnixOS systemd-host: durable store
# and CAS directories under /var/lib/kiln-mantle, declarative 5-host direct-LAN
# fleet topology manifests under /etc/kiln/mantle-*.json, the bounded Unix-socket
# Rust compiler cache daemon (`mantle-rust-cache.service`), the zero-Tailscale
# Iroh QUIC (`:7781` on LAN) + loopback HTTP (`127.0.0.1:7780`) CAS server
# (`mantle-cas-http.service`), and `kiln-ship-smoke`.
#
# Parity target: modules/mantle-fleet/default.nix.
fun onix =>
  let fleet = import "../lib/fleet-contracts.ncl" in
  let ca_contracts = import "../lib/ca-store-contracts.ncl" in
  let credentials = import "../lib/credentials.ncl" in
  let is_direct_lan_ipv4 = fleet.is_direct_lan_ipv4 in
  let is_private_bind_address = fun address =>
    address == "127.0.0.1"
    || is_direct_lan_ipv4 address
  in
  let DirectLanIpv4 = fleet.DirectLanIpv4 in
  let PrivateBindAddress =
    std.contract.from_predicate (fun v =>
      std.is_string v && is_private_bind_address v && v != "0.0.0.0"
    )
  in
  let is_lan_interface = fun v =>
    std.is_string v
    && std.string.length v > 0
    && v != "tailscale0"
    && !(std.string.is_match "[\\s\\n\\r]" v)
  in
  let LanInterface =
    std.contract.from_predicate is_lan_interface
  in
  let is_iroh_endpoint = fun v =>
    std.is_string v && std.string.is_match "^iroh://[0-9a-f]{64}$" v
  in
  let IrohEndpoint =
    std.contract.from_predicate is_iroh_endpoint
  in
  let LowerHex64 = fleet.LowerHex64 in
  let AbsolutePath =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
    )
  in
  let is_safe_exec_path = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[^\\s\\n\\r]+$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
    && !(std.string.is_match "(^|/)nix(-store)?$" v)
  in
  let SafeExecPath =
    std.contract.from_predicate is_safe_exec_path
  in
  let is_valid_target_system = fun v =>
    v == "x86_64-linux" || v == "aarch64-linux"
  in
  let TargetSystem =
    std.contract.from_predicate is_valid_target_system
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
    address | DirectLanIpv4,
    transport | std.contract.from_predicate (fun v => v == "iroh-only"),
    cache_endpoint | IrohEndpoint,
    iroh_port | onix.Port | optional,
    role | onix.NonEmptyString,
    capabilities | Array onix.NonEmptyString,
  }
  in
  let Builder = {
    host | onix.NonEmptyString,
    address | DirectLanIpv4,
    role | onix.NonEmptyString,
  }
  in
  let RemoteBuilder = {
    host | onix.NonEmptyString,
    address | DirectLanIpv4,
    transport | std.contract.from_predicate (fun v => v == "iroh-only"),
    endpoint | IrohEndpoint,
    iroh_port | onix.Port,
    systems | Array TargetSystem,
    max_jobs | onix.PositiveInteger,
    priority | onix.PositiveInteger,
    role | onix.NonEmptyString,
  }
  in
  let Project = {
    name | onix.NonEmptyString,
    path | AbsolutePath,
  }
  in
  let _validate_settings_impl = fun cfg =>
    let peer_hosts = cfg.cas_peers |> std.array.map (fun p => p.host) in
    let peer_addrs = cfg.cas_peers |> std.array.map (fun p => p.address) in
    let peer_eps = cfg.cas_peers |> std.array.map (fun p => p.cache_endpoint) in
    let bad_peer_addr = cfg.cas_peers |> std.array.filter (fun p => !(is_direct_lan_ipv4 p.address)) in
    let bad_peer_transport = cfg.cas_peers |> std.array.filter (fun p => p.transport != "iroh-only") in
    let bad_peer_ep = cfg.cas_peers |> std.array.filter (fun p => !(is_iroh_endpoint p.cache_endpoint)) in
    let builder_hosts = cfg.builders |> std.array.map (fun b => b.host) in
    let builder_addrs = cfg.builders |> std.array.map (fun b => b.address) in
    let bad_builder_addr = cfg.builders |> std.array.filter (fun b => !(is_direct_lan_ipv4 b.address)) in
    let has_remote_builders = std.record.has_field "remote_builders" cfg in
    let remote_builders = if has_remote_builders then cfg.remote_builders else [] in
    let remote_hosts = remote_builders |> std.array.map (fun b => b.host) in
    let remote_addrs = remote_builders |> std.array.map (fun b => b.address) in
    let remote_eps = remote_builders |> std.array.map (fun b => b.endpoint) in
    let bad_remote_addr = remote_builders |> std.array.filter (fun b => !(is_direct_lan_ipv4 b.address)) in
    let bad_remote_transport = remote_builders |> std.array.filter (fun b => b.transport != "iroh-only") in
    let bad_remote_ep = remote_builders |> std.array.filter (fun b => !(is_iroh_endpoint b.endpoint)) in
    let bad_remote_systems =
      remote_builders
      |> std.array.filter (fun b =>
        std.array.length b.systems == 0
        || (b.systems |> std.array.any (fun s => !(is_valid_target_system s)))
      )
    in
    let all_remote_systems = remote_builders |> std.array.flat_map (fun b => b.systems) in
    let has_rustc_wrapper_bin = std.record.has_field "rustc_wrapper_bin" cfg in
    let has_state_root = std.record.has_field "state_root" cfg in
    let has_ucan_verifying_key_file = std.record.has_field "ucan_verifying_key_file" cfg in
    let has_peer_timeout_ms = std.record.has_field "peer_timeout_ms" cfg in
    if !(is_private_bind_address cfg.cas_bind_address) then
      'Error {
        message = "mantle-fleet: cas_bind_address must be 127.0.0.1 or strict RFC1918 LAN IPv4 (CGNAT 100.64.0.0/10 and 0.0.0.0 are forbidden; got '%{cfg.cas_bind_address}')",
      }
    else if has_state_root && !(ca_contracts.is_unified_mantle_state_dir "%{cfg.state_root}/state") then
      'Error {
        message = "mantle-fleet: state_root/state must equal '/var/lib/kiln-mantle/state' (unified CA plane state dir; got '%{cfg.state_root}/state')",
      }
    else if has_peer_timeout_ms && !(ca_contracts.is_bounded_peer_timeout_ms cfg.peer_timeout_ms) then
      'Error {
        message = "mantle-fleet: peer_timeout_ms must be an integer in 100..=2500 (BoundedPeerTimeoutMs; got '%{std.to_string cfg.peer_timeout_ms}')",
      }
    else if has_ucan_verifying_key_file && !(ca_contracts.is_safe_ucan_path cfg.ucan_verifying_key_file) then
      'Error {
        message = "mantle-fleet: ucan_verifying_key_file must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'",
      }
    else if !(is_private_bind_address cfg.cas_iroh_bind_address) then
      'Error {
        message = "mantle-fleet: cas_iroh_bind_address must be 127.0.0.1 or strict RFC1918 LAN IPv4 (CGNAT 100.64.0.0/10 and 0.0.0.0 are forbidden; got '%{cfg.cas_iroh_bind_address}')",
      }
    else if !(is_lan_interface cfg.cas_iroh_interface) then
      'Error {
        message = "mantle-fleet: cas_iroh_interface must be a physical LAN interface and never tailscale0 (got '%{cfg.cas_iroh_interface}')",
      }
    else if has_rustc_wrapper_bin && !(is_safe_exec_path cfg.rustc_wrapper_bin) then
      'Error {
        message = "mantle-fleet: rustc_wrapper_bin must be a safe non-root absolute executable path without '..' or nix binaries",
      }
    else if std.array.length cfg.cas_peers == 0 then
      'Error {
        message = "mantle-fleet: cas_peers must declare at least one direct-LAN Iroh peer",
      }
    else if std.array.length bad_peer_addr > 0 then
      'Error {
        message = "mantle-fleet: every cas_peers address must be strict RFC1918 direct-LAN IPv4 (Tailscale CGNAT 100.64.0.0/10, 0.0.0.0, and loopback are forbidden)",
      }
    else if std.array.length bad_peer_transport > 0 then
      'Error {
        message = "mantle-fleet: every cas_peers transport must equal 'iroh-only'",
      }
    else if std.array.length bad_peer_ep > 0 then
      'Error {
        message = "mantle-fleet: every cas_peers cache_endpoint must match iroh://<64-hex>",
      }
    else if fleet.has_duplicates peer_hosts then
      'Error {
        message = "mantle-fleet: cas_peers host names must be unique",
      }
    else if fleet.has_duplicates peer_addrs then
      'Error {
        message = "mantle-fleet: cas_peers LAN IPv4 addresses must be unique",
      }
    else if fleet.has_duplicates peer_eps then
      'Error {
        message = "mantle-fleet: cas_peers cache_endpoint values must be unique",
      }
    else if std.array.length bad_builder_addr > 0 then
      'Error {
        message = "mantle-fleet: every builders address must be strict RFC1918 direct-LAN IPv4 (Tailscale CGNAT 100.64.0.0/10 is forbidden)",
      }
    else if fleet.has_duplicates builder_hosts then
      'Error {
        message = "mantle-fleet: builders host names must be unique",
      }
    else if fleet.has_duplicates builder_addrs then
      'Error {
        message = "mantle-fleet: builders LAN IPv4 addresses must be unique",
      }
    else if has_remote_builders && std.array.length remote_builders == 0 then
      'Error {
        message = "mantle-fleet: remote_builders must declare at least one direct-LAN cross-arch Iroh builder",
      }
    else if std.array.length bad_remote_addr > 0 then
      'Error {
        message = "mantle-fleet: every remote_builders address must be strict RFC1918 direct-LAN IPv4 (Tailscale CGNAT 100.64.0.0/10, 0.0.0.0, and loopback are forbidden)",
      }
    else if std.array.length bad_remote_transport > 0 then
      'Error {
        message = "mantle-fleet: every remote_builders transport must equal 'iroh-only' (SSH and Tailscale are forbidden)",
      }
    else if std.array.length bad_remote_ep > 0 then
      'Error {
        message = "mantle-fleet: every remote_builders endpoint must match iroh://<64-hex>",
      }
    else if std.array.length bad_remote_systems > 0 then
      'Error {
        message = "mantle-fleet: every remote_builders systems list must be non-empty and contain only 'x86_64-linux' or 'aarch64-linux'",
      }
    else if has_remote_builders && (!(std.array.elem "x86_64-linux" all_remote_systems) || !(std.array.elem "aarch64-linux" all_remote_systems)) then
      'Error {
        message = "mantle-fleet: remote_builders topology must provide both 'x86_64-linux' and 'aarch64-linux' offload routes",
      }
    else if fleet.has_duplicates remote_hosts then
      'Error {
        message = "mantle-fleet: remote_builders host names must be unique",
      }
    else if fleet.has_duplicates remote_addrs then
      'Error {
        message = "mantle-fleet: remote_builders LAN IPv4 addresses must be unique",
      }
    else if fleet.has_duplicates remote_eps then
      'Error {
        message = "mantle-fleet: remote_builders endpoints must be unique",
      }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/mantle-fleet",
        description = "Mantle CAS/Rust builder fleet executor: mantle-rust-cache Unix-socket daemon, zero-Tailscale direct-LAN Iroh QUIC (:7781) + loopback HTTP (:7780) mantle-cas-http, 5-host fleet topology manifests, and kiln-ship-smoke.",
        categories = ["build", "cache", "mantle"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/mantle-fleet/default.nix; this module emits the matching native OnixOS systemd-host units, manifests, and direct-LAN Iroh UDP firewall rule.",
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
          | ca_contracts.MantleStorePrefix
          | default
          = "/mantle/store",
        ucan_enforce
          | doc "Require signed, capability-attenuated Ed25519 UCAN bearer tokens on mantle-cas-http.service write endpoints."
          | Bool
          | default
          = true,
        ucan_verifying_key_file
          | doc "Path to the Ed25519 UCAN verifying public key file (outside /nix/store and /run/secrets, rejects '..')."
          | ca_contracts.SafeUcanPath
          | default
          = "/var/lib/kiln-mantle/ucan/ucan-verifying.pub",
        cas_http_enable
          | doc "Enable the zero-Tailscale direct-LAN Iroh QUIC (:7781) + loopback HTTP (:7780) mantle-cas-http.service listener."
          | Bool
          | default
          = true,
        cas_bind_address
          | doc "Loopback (127.0.0.1) or direct RFC1918 LAN bind address for local mantle-cas-http.service health/metrics/CLI."
          | PrivateBindAddress
          | default
          = "127.0.0.1",
        cas_iroh_bind_address
          | doc "Direct RFC1918 LAN or loopback bind address for Ed25519-pinned Iroh QUIC CAS listener (zero CGNAT 100.64.0.0/10)."
          | PrivateBindAddress
          | default
          = "192.168.1.130",
        cas_iroh_interface
          | doc "Physical LAN interface opening UDP cas_iroh_port (zero Tailscale dependency; tailscale0 is forbidden)."
          | LanInterface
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
        peer_timeout_ms
          | doc "Bounded peer connect/read-through timeout in milliseconds (100..=2500) preventing 10s offline-peer stalls."
          | ca_contracts.BoundedPeerTimeoutMs
          | default
          = 1500,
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
              address = "192.168.1.52",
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
              address = "192.168.1.52",
              role = "builder",
            },
          ],
        enable_rustc_wrapper
          | doc "Export fail-open pure-Nushell RUSTC_WRAPPER (/etc/kiln/mantle-rustc-wrapper.nu) delegating to mantle-rustc-wrapper when socket and policy are present."
          | Bool
          | default
          = true,
        rustc_wrapper_bin
          | doc "Absolute path to the mantle-rustc-wrapper executable invoked by the fail-open wrapper when mantle-rust-cache is active."
          | SafeExecPath
          | default
          = "/run/current-system/sw/bin/mantle-rustc-wrapper",
        remote_builders
          | doc "Declarative cross-arch direct-LAN Iroh QUIC remote builder routes written to /etc/kiln/mantle-remote-builders.json (zero Tailscale, zero SSH)."
          | Array RemoteBuilder
          | default
          = [
            {
              host = "britton-desktop",
              address = "192.168.1.252",
              transport = "iroh-only",
              endpoint = "iroh://28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
              iroh_port = 7781,
              systems = ["x86_64-linux"],
              max_jobs = 16,
              priority = 1,
              role = "coordinator+builder",
            },
            {
              host = "aspen2",
              address = "192.168.1.130",
              transport = "iroh-only",
              endpoint = "iroh://666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17",
              iroh_port = 7781,
              systems = ["x86_64-linux"],
              max_jobs = 8,
              priority = 2,
              role = "builder",
            },
            {
              host = "aspen1",
              address = "192.168.1.239",
              transport = "iroh-only",
              endpoint = "iroh://9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4",
              iroh_port = 7781,
              systems = ["x86_64-linux"],
              max_jobs = 8,
              priority = 3,
              role = "builder",
            },
            {
              host = "aspen3",
              address = "192.168.1.132",
              transport = "iroh-only",
              endpoint = "iroh://0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71",
              iroh_port = 7781,
              systems = ["x86_64-linux"],
              max_jobs = 8,
              priority = 4,
              role = "builder",
            },
            {
              host = "britton-mac-pro",
              address = "192.168.1.52",
              transport = "iroh-only",
              endpoint = "iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
              iroh_port = 7781,
              systems = ["aarch64-linux"],
              max_jobs = 12,
              priority = 1,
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
      let cfg = args.settings | SettingsConsistent in
      let _validated =
        _validate_settings_impl cfg
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let port_str = std.to_string cfg.cas_port in
      let iroh_port_str = std.to_string cfg.cas_iroh_port in
      let peer_timeout_ms_str = std.to_string cfg.peer_timeout_ms in
      let host_name = args.machine_name in
      let store_dir = "%{cfg.state_root}/store" in
      let cas_dir = "%{cfg.state_root}/cas" in
      let bundles_dir = "%{cfg.state_root}/bundles" in
      let state_dir | ca_contracts.UnifiedMantleStateDir = "%{cfg.state_root}/state" in
      let rust_cache_index_dir = "%{cfg.state_root}/rust-cache-index" in
      let ucan_dir = "%{cfg.state_root}/ucan" in
      let hyperstore_dir = "%{cfg.state_root}/hyperstore" in
      let onix_lowering_cache_dir = "%{hyperstore_dir}/onix-lowering" in
      let ucan_token_file = "/run/mantle-ca/cas-put.ucan" in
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
      let action_result_trust_file = "/etc/kiln/mantle-action-result-trust.json" in
      let remote_builders_file = "/etc/kiln/mantle-remote-builders.json" in
      let rustc_wrapper_script_path = "/etc/kiln/mantle-rustc-wrapper.nu" in
      let ensure_ucan_key_script_path = "/etc/kiln/ensure-ucan-key.nu" in
      let cas_keygen_script_path = "/etc/kiln/mantle-cas-keygen.nu" in
      let exec_mantle_script_path = "/etc/mantle-ca/exec-mantle.nu" in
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
      let action_result_producers =
        cfg.cas_peers
        |> std.array.map (fun peer => {
          host = peer.host,
          signer_name = peer.host,
          verifier_key_hex = strip_iroh_prefix peer.cache_endpoint,
          address = peer.address,
          iroh_endpoint = peer.cache_endpoint,
          iroh_port =
            if std.record.has_field "iroh_port" peer then peer.iroh_port else cfg.cas_iroh_port,
          transport = peer.transport,
          capabilities = peer.capabilities,
        })
        |> std.array.sort (fun a b => std.string.compare a.host b.host)
      in
      let action_result_trust_json =
        std.serialize 'Json {
          schema = "mantle-action-result-v1",
          policy_id = "aspen-fleet-action-result-trust-v1",
          transport = "iroh-only",
          require_ed25519_signature = true,
          allow_cgnat = false,
          allow_wildcard_bind = false,
          store_prefix = cfg.store_prefix,
          trusted_producers = action_result_producers,
        }
        ++ "\n"
      in
      let routes_for_system = fun sys =>
        cfg.remote_builders
        |> std.array.filter (fun b => std.array.elem sys b.systems)
        |> std.array.sort (fun a b =>
          if a.priority < b.priority then
            'Lesser
          else if a.priority > b.priority then
            'Greater
          else
            std.string.compare a.host b.host
        )
        |> std.array.map (fun b => b.host)
      in
      let remote_builders_json =
        std.serialize 'Json {
          schema = "kiln.mantle-remote-builders.v1",
          transport = "iroh-only",
          ssh_enabled = false,
          tailscale_enabled = false,
          store_prefix = cfg.store_prefix,
          routes = {
            "x86_64-linux" = routes_for_system "x86_64-linux",
            "aarch64-linux" = routes_for_system "aarch64-linux",
          },
          builders = cfg.remote_builders,
        }
        ++ "\n"
      in
      let policy_json =
        std.serialize 'Json {
          schema = "mantle-rustc-wrapper-policy-v1",
          policy_id = "kiln-fleet-local-v1",
          cache_mode = if cfg.cas_http_enable then "shared-read-write" else "local-read-write",
          failure_mode = "fail-open",
          socket_path = cache_socket_path,
          allowed_peer_uids = [ cfg.uid ],
          synthesize_cargo_contracts = true,
          readable_roots =
            [
              "%{cfg.home}/.cargo",
              "%{cfg.home}/.cargo-target",
              "%{cfg.home}/.local/state/worktrees",
              "%{cfg.home}/.rustup",
              "%{cfg.home}/git",
              "/mantle/store",
              "/nix/store",
              "/tmp",
            ]
            |> std.array.sort std.string.compare,
          writable_roots = ["%{cfg.home}/.cargo-target", "/tmp", work_dir] |> std.array.sort std.string.compare,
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
      let env_vars =
        {
          ONIX_MANTLE_STATE_DIR = state_dir,
          KILN_MANTLE_STORE = store_dir,
          KILN_MANTLE_STATE = state_dir,
          CRUNCH_STATE_DIR = state_dir,
          KILN_MANTLE_STORE_PREFIX = cfg.store_prefix,
          MANTLE_HYPERSTORE_CAS_URL = shared_endpoint,
          MANTLE_HYPERSTORE_QUORUM = "2",
          MANTLE_EVAL_CACHE_CAS_URL = shared_endpoint,
          ONIX_LOWERING_CACHE_DIR = onix_lowering_cache_dir,
          VERUS_Z3_HYPERSTORE_DOMAIN = "verus-z3",
          MANTLE_CAS_UCAN_TOKEN_FILE = ucan_token_file,
          MANTLE_CAS_PEER_TIMEOUT_MS = peer_timeout_ms_str,
          KILN_MANTLE_BUILDERS_FILE = builders_file,
          KILN_MANTLE_CAS_PEERS_FILE = cas_peers_file,
          MANTLE_CAS_PEERS = cas_peers_file,
          MANTLE_ACTION_RESULT_TRUST_POLICY = action_result_trust_file,
          MANTLE_REMOTE_BUILDERS_FILE = remote_builders_file,
          KILN_MANTLE_PROJECTS_FILE = projects_file,
          KILN_MANTLE_RUST_CACHE_SOCKET = cache_socket_path,
          MANTLE_RUST_CACHE_POLICY = policy_file,
          KILN_SHIP_BUNDLE_DIR = bundles_dir,
          KILN_SHIP_ACTIVE_DIR = kiln_ship_active_dir,
        }
        & (
          if cfg.enable_rustc_wrapper then
            {
              RUSTC_WRAPPER = rustc_wrapper_script_path,
              MANTLE_RUSTC_WRAPPER_BIN = cfg.rustc_wrapper_bin,
            }
          else
            {}
        )
      in
      let systemd_ca_plane_env_conf =
        m%"
          # Managed by OnixOS module onix-core/mantle-fleet. Do not edit manually.
          ONIX_MANTLE_STATE_DIR=%{state_dir}
          KILN_MANTLE_STATE=%{state_dir}
          CRUNCH_STATE_DIR=%{state_dir}
          MANTLE_HYPERSTORE_CAS_URL=%{shared_endpoint}
          MANTLE_HYPERSTORE_QUORUM=2
          MANTLE_EVAL_CACHE_CAS_URL=%{shared_endpoint}
          ONIX_LOWERING_CACHE_DIR=%{onix_lowering_cache_dir}
          VERUS_Z3_HYPERSTORE_DOMAIN=verus-z3
          MANTLE_CAS_UCAN_TOKEN_FILE=%{ucan_token_file}
          MANTLE_CAS_PEER_TIMEOUT_MS=%{peer_timeout_ms_str}
        "%
      in
      let hyperstore_env_nu =
        m%"
          # Managed by OnixOS module onix-core/mantle-fleet. Do not edit manually.
          export-env {
            $env.ONIX_MANTLE_STATE_DIR = "%{state_dir}"
            $env.KILN_MANTLE_STATE = "%{state_dir}"
            $env.CRUNCH_STATE_DIR = "%{state_dir}"
            $env.MANTLE_HYPERSTORE_CAS_URL = "%{shared_endpoint}"
            $env.MANTLE_HYPERSTORE_QUORUM = "2"
            $env.MANTLE_EVAL_CACHE_CAS_URL = "%{shared_endpoint}"
            $env.ONIX_LOWERING_CACHE_DIR = "%{onix_lowering_cache_dir}"
            $env.VERUS_Z3_HYPERSTORE_DOMAIN = "verus-z3"
            $env.MANTLE_CAS_UCAN_TOKEN_FILE = "%{ucan_token_file}"
            $env.MANTLE_CAS_PEER_TIMEOUT_MS = "%{peer_timeout_ms_str}"
          }
        "%
      in
      let cas_keygen_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Pure-Nushell atomic Ed25519 Iroh secret key bootstrap for mantle-cas-keygen.service.
          # Managed by OnixOS module onix-core/mantle-fleet.
          # Runs under systemd UMask=0077 so the newly created temp file and final key have mode 0600.
          def main []: nothing -> nothing {
            let cas_dir = "%{cas_dir}"
            let key_path = "%{cas_dir}/iroh-secret.key"

            if not ($cas_dir | path exists) {
              mkdir $cas_dir
            }
            if ($key_path | path exists) {
              return
            }

            let hex = (random binary 32 | encode hex | str lowercase)
            if ($hex | str length) != 64 {
              print -e "mantle-cas-keygen: generated key hex length != 64"
              exit 1
            }
            let tmp_path = ($cas_dir | path join $".iroh-secret.key.($nu.pid).(random chars --length 8).tmp")
            $"($hex)\n" | save --raw --force $tmp_path
            try {
              mv --no-clobber $tmp_path $key_path
            } catch { |err|
              if ($tmp_path | path exists) {
                rm --force $tmp_path
              }
              if not ($key_path | path exists) {
                print -e $"mantle-cas-keygen: failed to persist ($key_path): ($err.msg)"
                exit 1
              }
            }
            if ($tmp_path | path exists) {
              rm --force $tmp_path
            }
          }
        "%
      in
      let ensure_ucan_key_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Pure-Nushell UCAN keypair bootstrap for mantle-cas-http.service (ExecStartPre).
          # Managed by OnixOS module onix-core/mantle-fleet.
          # Runs under systemd UMask=0077 so newly created directories have mode 0700.
          def main []: nothing -> nothing {
            let ucan_dir = "%{ucan_dir}"
            let verifying_key = "%{cfg.ucan_verifying_key_file}"
            let mantle_bin = "%{p."mantle-bin"}/bin/mantle"

            mkdir $ucan_dir
            let key_parent = ($verifying_key | path dirname)
            if not ($key_parent | path exists) {
              mkdir $key_parent
            }

            if ($verifying_key | path exists) {
              return
            }

            let probe = (try { ^$mantle_bin ucan --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
            if $probe.exit_code != 0 {
              print -e "mantle-cas-http ExecStartPre: mantle binary does not yet support 'mantle ucan'; skipping transitional keygen"
              return
            }

            let gen = (^$mantle_bin ucan keygen --out-dir $ucan_dir --json | complete)
            if $gen.exit_code != 0 {
              print -e $"mantle-cas-http ExecStartPre: mantle ucan keygen failed: ($gen.stderr | str trim)"
              exit $gen.exit_code
            }
          }
        "%
      in
      let fish_env_lines =
        env_vars
        |> std.record.to_array
        |> std.array.map (fun entry => "set -gx %{entry.field} %{shell_arg entry.value}")
        |> std.string.join "\n"
      in
      let rustc_wrapper_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Fail-open Mantle rustc wrapper managed by OnixOS module onix-core/mantle-fleet.
          # Canonicalizes wrapper binary and policy symlinks (mantle-rustc-wrapper opens
          # MANTLE_RUST_CACHE_POLICY with O_NOFOLLOW) and delegates when binary, policy,
          # Unix socket, and rustc args are all present; otherwise invokes rustc directly
          # so offline/recovery builds never break.
          def --wrapped main [rustc: string, ...args: string] {
            if ($env.MANTLE_RUSTC_WRAPPER_DISABLE? | default "0") == "1" {
              ^$rustc ...$args
              exit $env.LAST_EXIT_CODE
            }
            let wrapper = ($env.MANTLE_RUSTC_WRAPPER_BIN? | default "%{cfg.rustc_wrapper_bin}")
            let policy = ($env.MANTLE_RUST_CACHE_POLICY? | default "%{policy_file}")
            let sock = ($env.KILN_MANTLE_RUST_CACHE_SOCKET? | default "%{cache_socket_path}")
            let wrapper_real = (try { $wrapper | path expand } catch { "" })
            let policy_real = (try { $policy | path expand } catch { "" })
            if ($wrapper_real | is-not-empty) and (($wrapper_real | path type) == "file") and ($policy_real | is-not-empty) and (($policy_real | path type) == "file") and ($sock | path exists) and (($sock | path type) == "socket") and ($args | is-not-empty) {
              with-env { MANTLE_RUST_CACHE_POLICY: $policy_real } {
                ^$wrapper_real $rustc ...$args
              }
              exit $env.LAST_EXIT_CODE
            } else {
              ^$rustc ...$args
              exit $env.LAST_EXIT_CODE
            }
          }
        "%
      in
      let rust_cache_env_nu =
        m%"
          # Managed by OnixOS module onix-core/mantle-fleet. Do not edit manually.
          export-env {
            $env.ONIX_MANTLE_STATE_DIR = "%{state_dir}"
            $env.KILN_MANTLE_STATE = "%{state_dir}"
            $env.MANTLE_CAS_PEERS = "%{cas_peers_file}"
            $env.MANTLE_ACTION_RESULT_TRUST_POLICY = "%{action_result_trust_file}"
            $env.MANTLE_REMOTE_BUILDERS_FILE = "%{remote_builders_file}"
            $env.MANTLE_RUST_CACHE_POLICY = "%{policy_file}"
            $env.KILN_MANTLE_RUST_CACHE_SOCKET = "%{cache_socket_path}"
            if ("RUSTC_WRAPPER" not-in $env) {
              $env.RUSTC_WRAPPER = "%{rustc_wrapper_script_path}"
            }
            if ("MANTLE_RUSTC_WRAPPER_BIN" not-in $env) {
              $env.MANTLE_RUSTC_WRAPPER_BIN = "%{cfg.rustc_wrapper_bin}"
            }
          }
        "%
      in
      let wrapper_files =
        if cfg.enable_rustc_wrapper then
          {
            "kiln/mantle-rustc-wrapper.nu" = {
              text = rustc_wrapper_nu,
              mode = "0755",
            },
            "kiln/mantle-rust-cache-env.nu" = {
              text = rust_cache_env_nu,
              mode = "0644",
            },
          }
        else
          {}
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
      let cas_env =
        [
          "ONIX_MANTLE_STATE_DIR=%{state_dir}",
          "KILN_MANTLE_STATE=%{state_dir}",
          "CRUNCH_STATE_DIR=%{state_dir}",
          "MANTLE_CAS_PEERS=%{cas_peers_file}",
          "MANTLE_CAS_PEER_TIMEOUT_MS=%{peer_timeout_ms_str}",
          "PATH=/run/current-system/sw/bin:/usr/bin:/bin",
        ]
        @ (
          if cfg.ucan_enforce then
            ["MANTLE_CAS_UCAN_VERIFYING_KEY_FILE=%{cfg.ucan_verifying_key_file}"]
          else
            []
        )
      in
      let rust_cache_load_credentials =
        if cfg.cas_http_enable then
          ["iroh-secret-key:%{cas_dir}/iroh-secret.key"]
        else
          []
      in
      let rust_cache_env = [
        "ONIX_MANTLE_STATE_DIR=%{state_dir}",
        "KILN_MANTLE_STATE=%{state_dir}",
        "MANTLE_CAS_PEERS=%{cas_peers_file}",
        "MANTLE_CAS_PEER_TIMEOUT_MS=%{peer_timeout_ms_str}",
        "MANTLE_CAS_UCAN_TOKEN_FILE=%{ucan_token_file}",
        "MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=1",
        "MANTLE_COMPILE_SLOT_FAIRNESS=fewest-held",
        "MANTLE_ACTION_RESULT_TRUST_POLICY=%{action_result_trust_file}",
      ]
      in
      let cas_unit =
        if cfg.cas_http_enable then
          {
            "mantle-cas-keygen.service" = {
              sections = {
                Unit = {
                  Description = "Mantle atomic Ed25519 Iroh secret key bootstrap",
                  After = ["local-fs.target"],
                  Before = ["mantle-cas-http.service", "mantle-rust-cache.service"],
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  User = cfg.user,
                  Group = cfg.group,
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file %{cas_keygen_script_path}",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = [cas_dir],
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "mantle-cas-http.service" = {
              sections = {
                Unit = {
                  Description = "Mantle zero-Tailscale Iroh QUIC + loopback HTTP CAS service",
                  Requires = ["mantle-cas-keygen.service"],
                  After = ["local-fs.target", "mantle-cas-keygen.service", "network-online.target"],
                  Wants = ["network-online.target"],
                },
                Service = {
                  Type = "simple",
                  User = cfg.user,
                  Group = cfg.group,
                  Environment = cas_env,
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file %{ensure_ucan_key_script_path}",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file %{exec_mantle_script_path} %{p."mantle-bin"}/bin/mantle rust-cache cas-serve --bind %{cfg.cas_bind_address}:%{port_str} --store %{cas_dir} --iroh-bind %{cfg.cas_iroh_bind_address}:%{iroh_port_str} --iroh-secret-key %{cas_dir}/iroh-secret.key --peers %{cas_peers_file} --host %{host_name}",
                  Restart = "on-failure",
                  RestartSec = "5",
                  TimeoutStopSec = "30",
                  KillSignal = "SIGTERM",
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  RestrictAddressFamilies = ["AF_INET", "AF_INET6"],
                  ProtectSystem = "strict",
                  ReadWritePaths = [cfg.state_root, cas_dir, "-%{ucan_dir}"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      std.seq _validated {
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
            "d %{state_dir} 0755 %{cfg.user} %{cfg.group} -",
            "d %{rust_cache_index_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{ucan_dir} 0700 %{cfg.user} %{cfg.group} -",
            "d %{hyperstore_dir} 0755 %{cfg.user} %{cfg.group} -",
            "d %{onix_lowering_cache_dir} 0755 %{cfg.user} %{cfg.group} -",
            "d %{rust_cache_receipts_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{work_dir} 0750 %{cfg.user} %{cfg.group} -",
            "d %{runtime_dir} 0700 %{cfg.user} %{cfg.group} -",
            "d %{kiln_ship_runtime_dir} 0755 %{cfg.user} %{cfg.group} -",
          ],
          files =
            {
              "kiln/mantle-cas-peers.json".text = cas_peers_json,
              "kiln/mantle-builders.json".text = builders_json,
              "kiln/mantle-projects.json".text = projects_json,
              "kiln/mantle-rust-cache-policy.json".text = policy_json,
              "kiln/mantle-action-result-trust.json".text = action_result_trust_json,
              "kiln/mantle-remote-builders.json".text = remote_builders_json,
              "kiln/ensure-ucan-key.nu" = {
                text = ensure_ucan_key_nu,
                mode = "0755",
              },
              "kiln/mantle-cas-keygen.nu" = {
                text = cas_keygen_nu,
                mode = "0755",
              },
              "kiln/kiln-ship-smoke.nu" = {
                text = smoke_script,
                mode = "0755",
              },
              "systemd/environment.d/50-mantle-ca-plane.conf" = {
                text = systemd_ca_plane_env_conf,
                mode = "0644",
              },
              "mantle-ca/hyperstore-env.nu" = {
                text = hyperstore_env_nu,
                mode = "0644",
              },
              "fish/conf.d/onixos-mantle-fleet.fish".text =
                "# Fish does not read /etc/profile; export Mantle fleet environment variables.\n"
                ++ fish_env_lines
                ++ "\n",
            }
            & wrapper_files,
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
                          [
                            "local-fs.target",
                            "mantle-cas-keygen.service",
                            "mantle-cas-http.service",
                          ]
                        else
                          ["local-fs.target"],
                    }
                    & (
                      if cfg.cas_http_enable then
                        {
                          Requires = ["mantle-cas-keygen.service"],
                          Wants = ["mantle-cas-http.service"],
                        }
                      else
                        {}
                    ),
                  Service =
                    {
                      Type = "simple",
                      User = cfg.user,
                      Group = cfg.group,
                      RuntimeDirectory = runtime_dir_name,
                      RuntimeDirectoryMode = "0700",
                      Environment = rust_cache_env,
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file %{exec_mantle_script_path} %{p."mantle-bin"}/bin/mantle --state-dir %{rust_cache_index_dir} --store %{store_dir} rust-cache serve --policy /run/current-system%{policy_file} --receipt-dir %{rust_cache_receipts_dir}",
                      Restart = "on-failure",
                      RestartSec = "5",
                      TimeoutStopSec = "30",
                      KillSignal = "SIGTERM",
                      UMask = "0077",
                      NoNewPrivileges = "true",
                      RestrictSUIDSGID = "true",
                      LockPersonality = "true",
                      RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_NETLINK"],
                      ProtectSystem = "strict",
                      InaccessiblePaths = [cas_dir],
                      ReadWritePaths = [
                        store_dir,
                        state_dir,
                        "-%{rust_cache_index_dir}",
                        rust_cache_receipts_dir,
                        work_dir,
                        runtime_dir,
                        "-/tmp",
                        "-%{cfg.home}/.cargo-target",
                      ],
                    }
                    & (
                      if std.array.length rust_cache_load_credentials > 0 then
                        { LoadCredential = rust_cache_load_credentials }
                      else
                        {}
                    ),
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
      let no_wrapper = run { enable_rustc_wrapper = false } in
      let ucan_off = run { ucan_enforce = false } in
      let sample_peers = std.deserialize 'Json sample.files."kiln/mantle-cas-peers.json".text in
      let sample_builders = std.deserialize 'Json sample.files."kiln/mantle-builders.json".text in
      let sample_policy = std.deserialize 'Json sample.files."kiln/mantle-rust-cache-policy.json".text in
      let sample_action_trust = std.deserialize 'Json sample.files."kiln/mantle-action-result-trust.json".text in
      let sample_remote_builders = std.deserialize 'Json sample.files."kiln/mantle-remote-builders.json".text in
      let disabled_policy = std.deserialize 'Json disabled.files."kiln/mantle-rust-cache-policy.json".text in
      let mac_pro_peers = sample_peers.peers |> std.array.filter (fun peer => peer.host == "britton-mac-pro") in
      let mac_pro_peer = std.array.first mac_pro_peers in
      let mac_pro_builders = sample_builders.builders |> std.array.filter (fun b => b.host == "britton-mac-pro") in
      let mac_pro_builder = std.array.first mac_pro_builders in
      let expected_source_id = "mantle-rust-source://blake3/3bb60c72c5c1a3ea54864cb56a7952f827fd309794b901886cc2d1dad9343e92" in
      let peer_hosts = sample_peers.peers |> std.array.map (fun peer => peer.host) |> std.array.sort std.string.compare in
      let builder_hosts = sample_builders.builders |> std.array.map (fun b => b.host) |> std.array.sort std.string.compare in
      let action_trust_hosts = sample_action_trust.trusted_producers |> std.array.map (fun p => p.host) in
      let base_valid_cfg = {
        cas_bind_address = "127.0.0.1",
        cas_iroh_bind_address = "192.168.1.130",
        cas_iroh_interface = "enp191s0",
        rustc_wrapper_bin = "/run/current-system/sw/bin/mantle-rustc-wrapper",
        cas_peers = sample_peers.peers,
        builders = sample_builders.builders,
        remote_builders = sample_remote_builders.builders,
      }
      in
      [
        sample.packages
        == [
          "/nix/store/00000000000000000000000000000000-mantle-bin",
          "/nix/store/00000000000000000000000000000000-bubblewrap",
          "/nix/store/00000000000000000000000000000000-fuse3",
        ],
        sample.wrappers.fusermount3.setuid
        && sample.wrappers.fusermount3.source == "/nix/store/00000000000000000000000000000000-fuse3/bin/fusermount3",
        sample.environment.ONIX_MANTLE_STATE_DIR == "/var/lib/kiln-mantle/state",
        sample.environment.KILN_MANTLE_STATE == "/var/lib/kiln-mantle/state",
        sample.environment.MANTLE_CAS_PEER_TIMEOUT_MS == "1500",
        sample.environment.MANTLE_CAS_PEERS == "/etc/kiln/mantle-cas-peers.json",
        sample.environment.KILN_MANTLE_STORE_PREFIX == "/mantle/store",
        sample.environment.KILN_MANTLE_RUST_CACHE_SOCKET == "/run/mantle-rust-cache/daemon.sock",
        sample.environment.MANTLE_RUST_CACHE_POLICY == "/etc/kiln/mantle-rust-cache-policy.json",
        sample.environment.MANTLE_ACTION_RESULT_TRUST_POLICY == "/etc/kiln/mantle-action-result-trust.json",
        sample.environment.MANTLE_REMOTE_BUILDERS_FILE == "/etc/kiln/mantle-remote-builders.json",
        sample.environment.RUSTC_WRAPPER == "/etc/kiln/mantle-rustc-wrapper.nu",
        sample.environment.MANTLE_RUSTC_WRAPPER_BIN == "/run/current-system/sw/bin/mantle-rustc-wrapper",
        !(std.record.has_field "RUSTC_WRAPPER" no_wrapper.environment),
        !(std.record.has_field "kiln/mantle-rustc-wrapper.nu" no_wrapper.files),
        sample.files."kiln/mantle-rustc-wrapper.nu".mode == "0755",
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "try { $wrapper | path expand } catch { \"\" }" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "try { $policy | path expand } catch { \"\" }" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "($policy_real | path type) == \"file\"" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "($wrapper_real | path type) == \"file\"" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "($args | is-not-empty)" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "with-env { MANTLE_RUST_CACHE_POLICY: $policy_real }" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "path type) == \"socket\"" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        std.string.contains "^$rustc ...$args" sample.files."kiln/mantle-rustc-wrapper.nu".text,
        !(std.string.contains "/bin/sh" sample.files."kiln/mantle-rustc-wrapper.nu".text),
        !(std.string.contains "/bin/bash" sample.files."kiln/mantle-rustc-wrapper.nu".text),
        std.string.contains "ONIX_MANTLE_STATE_DIR /var/lib/kiln-mantle/state" sample.files."fish/conf.d/onixos-mantle-fleet.fish".text,
        std.string.contains "MANTLE_CAS_PEERS /etc/kiln/mantle-cas-peers.json" sample.files."fish/conf.d/onixos-mantle-fleet.fish".text,
        std.string.contains "RUSTC_WRAPPER /etc/kiln/mantle-rustc-wrapper.nu" sample.files."fish/conf.d/onixos-mantle-fleet.fish".text,
        std.string.contains "MANTLE_RUST_CACHE_POLICY /etc/kiln/mantle-rust-cache-policy.json" sample.files."fish/conf.d/onixos-mantle-fleet.fish".text,
        # Shared mantle-action-result-v1 fleet trust policy (all 5 hosts, Ed25519, zero CGNAT, zero 0.0.0.0)
        sample_action_trust.schema == "mantle-action-result-v1",
        sample_action_trust.policy_id == "aspen-fleet-action-result-trust-v1",
        sample_action_trust.transport == "iroh-only",
        sample_action_trust.require_ed25519_signature == true,
        sample_action_trust.allow_cgnat == false,
        sample_action_trust.allow_wildcard_bind == false,
        action_trust_hosts == ["aspen1", "aspen2", "aspen3", "britton-desktop", "britton-mac-pro"],
        sample_action_trust.trusted_producers |> std.array.all (fun p => is_direct_lan_ipv4 p.address && is_iroh_endpoint p.iroh_endpoint && fleet.is_lower_hex64 p.verifier_key_hex),
        !(std.string.contains "\"100." sample.files."kiln/mantle-action-result-trust.json".text),
        !(std.string.contains "\"0.0.0.0\"" sample.files."kiln/mantle-action-result-trust.json".text),
        # Cross-arch direct-LAN Iroh remote builders topology (zero SSH, zero Tailscale)
        sample_remote_builders.schema == "kiln.mantle-remote-builders.v1",
        sample_remote_builders.transport == "iroh-only",
        sample_remote_builders.ssh_enabled == false,
        sample_remote_builders.tailscale_enabled == false,
        sample_remote_builders.routes."x86_64-linux" == ["britton-desktop", "aspen2", "aspen1", "aspen3"],
        sample_remote_builders.routes."aarch64-linux" == ["britton-mac-pro"],
        std.array.length sample_remote_builders.builders == 5,
        sample_remote_builders.builders |> std.array.all (fun b => is_direct_lan_ipv4 b.address && b.transport == "iroh-only" && is_iroh_endpoint b.endpoint && b.iroh_port == 7781),
        !(std.string.contains "\"100." sample.files."kiln/mantle-remote-builders.json".text),
        !(std.string.contains "\"0.0.0.0\"" sample.files."kiln/mantle-remote-builders.json".text),
        # 5-host symmetric direct-LAN mantle-cas-peers.json & mantle-builders.json (including britton-mac-pro @ 192.168.1.52:7781, zero CGNAT)
        sample_peers.schema == "kiln.mantle-cas-peers.v1",
        sample_peers.transport == "iroh-only",
        sample_peers.store_prefix == "/mantle/store",
        std.array.length sample_peers.peers == 5,
        peer_hosts == ["aspen1", "aspen2", "aspen3", "britton-desktop", "britton-mac-pro"],
        sample_peers.peers |> std.array.all (fun peer => is_direct_lan_ipv4 peer.address && peer.iroh_port == 7781 && is_iroh_endpoint peer.cache_endpoint),
        std.array.length mac_pro_peers == 1,
        mac_pro_peer.address == "192.168.1.52",
        mac_pro_peer.iroh_port == 7781,
        mac_pro_peer.cache_endpoint == "iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
        !(std.string.contains "\"100." sample.files."kiln/mantle-cas-peers.json".text),
        std.string.contains "\"iroh://666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17\"" sample.files."kiln/mantle-cas-peers.json".text,
        std.string.contains "\"iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47\"" sample.files."kiln/mantle-cas-peers.json".text,
        sample_builders.schema == "kiln.mantle-builders.v1",
        std.array.length sample_builders.builders == 5,
        builder_hosts == ["aspen1", "aspen2", "aspen3", "britton-desktop", "britton-mac-pro"],
        sample_builders.builders |> std.array.all (fun b => is_direct_lan_ipv4 b.address),
        std.array.length mac_pro_builders == 1,
        mac_pro_builder.address == "192.168.1.52",
        !(std.string.contains "\"100." sample.files."kiln/mantle-builders.json".text),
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
        std.string.contains "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/mantle-ca/exec-mantle.nu /nix/store/00000000000000000000000000000000-mantle-bin/bin/mantle rust-cache cas-serve" sample.units."mantle-cas-http.service".sections.Service.ExecStart,
        std.string.contains "--bind 127.0.0.1:7780 --store /var/lib/kiln-mantle/cas --iroh-bind 192.168.1.130:7781" sample.units."mantle-cas-http.service".sections.Service.ExecStart,
        sample.units."mantle-cas-http.service".wanted_by == ["multi-user.target"],
        # UCAN enforcement, ExecStartPre keygen, and unified CA-plane environment files
        sample.units."mantle-cas-http.service".sections.Service.ExecStartPre == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/kiln/ensure-ucan-key.nu",
        std.array.elem "MANTLE_CAS_UCAN_VERIFYING_KEY_FILE=/var/lib/kiln-mantle/ucan/ucan-verifying.pub" sample.units."mantle-cas-http.service".sections.Service.Environment,
        std.array.elem "CRUNCH_STATE_DIR=/var/lib/kiln-mantle/state" sample.units."mantle-cas-http.service".sections.Service.Environment,
        std.array.elem "MANTLE_CAS_PEER_TIMEOUT_MS=1500" sample.units."mantle-cas-http.service".sections.Service.Environment,
        !(std.array.elem "MANTLE_CAS_UCAN_VERIFYING_KEY_FILE=/var/lib/kiln-mantle/ucan/ucan-verifying.pub" ucan_off.units."mantle-cas-http.service".sections.Service.Environment),
        sample.files."kiln/ensure-ucan-key.nu".mode == "0755",
        std.string.contains "ucan --help" sample.files."kiln/ensure-ucan-key.nu".text,
        std.string.contains "ucan keygen --out-dir" sample.files."kiln/ensure-ucan-key.nu".text,
        sample.files."systemd/environment.d/50-mantle-ca-plane.conf".mode == "0644",
        std.string.contains "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "KILN_MANTLE_STATE=/var/lib/kiln-mantle/state" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "CRUNCH_STATE_DIR=/var/lib/kiln-mantle/state" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "MANTLE_HYPERSTORE_CAS_URL=http://127.0.0.1:7780" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "MANTLE_HYPERSTORE_QUORUM=2" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "MANTLE_EVAL_CACHE_CAS_URL=http://127.0.0.1:7780" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "ONIX_LOWERING_CACHE_DIR=/var/lib/kiln-mantle/hyperstore/onix-lowering" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "VERUS_Z3_HYPERSTORE_DOMAIN=verus-z3" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "MANTLE_CAS_UCAN_TOKEN_FILE=/run/mantle-ca/cas-put.ucan" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        std.string.contains "MANTLE_CAS_PEER_TIMEOUT_MS=1500" sample.files."systemd/environment.d/50-mantle-ca-plane.conf".text,
        sample.files."mantle-ca/hyperstore-env.nu".mode == "0644",
        std.string.contains "$env.MANTLE_HYPERSTORE_QUORUM = \"2\"" sample.files."mantle-ca/hyperstore-env.nu".text,
        std.string.contains "$env.CRUNCH_STATE_DIR = \"/var/lib/kiln-mantle/state\"" sample.files."mantle-ca/hyperstore-env.nu".text,
        std.string.contains "$env.MANTLE_CAS_PEER_TIMEOUT_MS = \"1500\"" sample.files."mantle-ca/hyperstore-env.nu".text,
        ca_contracts.assert_no_split_mantle_state_dirs sample,
        std.string.contains "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/mantle-ca/exec-mantle.nu /nix/store/00000000000000000000000000000000-mantle-bin/bin/mantle --state-dir /var/lib/kiln-mantle/rust-cache-index" sample.units."mantle-rust-cache.service".sections.Service.ExecStart,
        std.array.elem "/var/lib/kiln-mantle/state" sample.units."mantle-rust-cache.service".sections.Service.ReadWritePaths,
        std.array.elem "d /var/lib/kiln-mantle/state 0755 brittonr brittonr -" sample.tmpfiles,
        !(std.array.elem "d /var/lib/kiln-mantle/state 0750 brittonr brittonr -" sample.tmpfiles),
        std.array.elem "d /var/lib/kiln-mantle/ucan 0700 brittonr brittonr -" sample.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/hyperstore/onix-lowering 0755 brittonr brittonr -" sample.tmpfiles,
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { peer_timeout_ms | force = 5000 }))
          "BoundedPeerTimeoutMs",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { peer_timeout_ms | force = 50 }))
          "BoundedPeerTimeoutMs",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { ucan_verifying_key_file | force = "/nix/store/aaaa-ucan/ucan-verifying.pub" }))
          "ucan_verifying_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { ucan_verifying_key_file | force = "/run/secrets/ucan-verifying.pub" }))
          "ucan_verifying_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { ucan_verifying_key_file | force = "/var/lib/kiln-mantle/../etc/ucan.pub" }))
          "ucan_verifying_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { state_root | force = "/root/.local/state/onix" }))
          "/var/lib/kiln-mantle/state",
        std.string.contains "rust-cache serve --policy /run/current-system/etc/kiln/mantle-rust-cache-policy.json" sample.units."mantle-rust-cache.service".sections.Service.ExecStart,
        # Atomic cold-boot keygen unit eliminates 243/CREDENTIALS race
        std.record.has_field "mantle-cas-keygen.service" sample.units,
        sample.units."mantle-cas-keygen.service".sections.Unit.After == ["local-fs.target"],
        sample.units."mantle-cas-keygen.service".sections.Unit.Before == ["mantle-cas-http.service", "mantle-rust-cache.service"],
        sample.units."mantle-cas-keygen.service".sections.Service.Type == "oneshot",
        sample.units."mantle-cas-keygen.service".sections.Service.RemainAfterExit == "true",
        sample.units."mantle-cas-keygen.service".sections.Service.UMask == "0077",
        sample.units."mantle-cas-keygen.service".sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/kiln/mantle-cas-keygen.nu",
        sample.units."mantle-cas-keygen.service".sections.Service.ReadWritePaths == ["/var/lib/kiln-mantle/cas"],
        sample.units."mantle-cas-keygen.service".wanted_by == ["multi-user.target"],
        sample.files."kiln/mantle-cas-keygen.nu".mode == "0755",
        std.string.contains "random binary 32 | encode hex | str lowercase" sample.files."kiln/mantle-cas-keygen.nu".text,
        std.string.contains "mv --no-clobber" sample.files."kiln/mantle-cas-keygen.nu".text,
        !(std.string.contains "/bin/sh" sample.files."kiln/mantle-cas-keygen.nu".text),
        !(std.string.contains "/bin/bash" sample.files."kiln/mantle-cas-keygen.nu".text),
        sample.units."mantle-cas-http.service".sections.Unit.Requires == ["mantle-cas-keygen.service"],
        sample.units."mantle-cas-http.service".sections.Unit.After == ["local-fs.target", "mantle-cas-keygen.service", "network-online.target"],
        # mantle-rust-cache requires keygen, wants only cas-http (zero aspen-vault/ucan-mint/onix-creds-agent Wants=), isolates cas/
        sample.units."mantle-rust-cache.service".sections.Unit.Requires == ["mantle-cas-keygen.service"],
        sample.units."mantle-rust-cache.service".sections.Unit.After
        == [
          "local-fs.target",
          "mantle-cas-keygen.service",
          "mantle-cas-http.service",
        ],
        sample.units."mantle-rust-cache.service".sections.Unit.Wants == ["mantle-cas-http.service"],
        !(std.array.elem "aspen-vault.service" sample.units."mantle-rust-cache.service".sections.Unit.Wants),
        !(std.array.elem "mantle-ca-ucan-mint.service" sample.units."mantle-rust-cache.service".sections.Unit.Wants),
        !(std.array.elem "onix-creds-agent.socket" sample.units."mantle-rust-cache.service".sections.Unit.Wants),
        sample.units."mantle-rust-cache.service".sections.Service.LoadCredential
        == ["iroh-secret-key:/var/lib/kiln-mantle/cas/iroh-secret.key"],
        sample.units."mantle-rust-cache.service".sections.Service.InaccessiblePaths == ["/var/lib/kiln-mantle/cas"],
        std.array.elem "MANTLE_CAS_UCAN_TOKEN_FILE=/run/mantle-ca/cas-put.ucan" sample.units."mantle-rust-cache.service".sections.Service.Environment,
        !(std.record.has_field "LoadCredential" disabled.units."mantle-rust-cache.service".sections.Service),
        !(std.record.has_field "Requires" disabled.units."mantle-rust-cache.service".sections.Unit),
        disabled.units."mantle-rust-cache.service".sections.Unit.After == ["local-fs.target"],
        !(std.record.has_field "Wants" disabled.units."mantle-rust-cache.service".sections.Unit),
        !(std.record.has_field "mantle-cas-keygen.service" disabled.units),
        credentials.assert_zero_clan_vars { host = sample },
        sample.units."mantle-rust-cache.service".sections.Service.RestrictAddressFamilies == ["AF_UNIX", "AF_INET", "AF_NETLINK"],
        sample.units."mantle-rust-cache.service".wanted_by == ["multi-user.target"],
        sample.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        sample.firewall.interfaces.enp191s0.allowed_udp_ports == [7781],
        loopback.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        !(std.record.has_field "mantle-cas-http.service" disabled.units),
        disabled.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        disabled.firewall.interfaces.enp191s0.allowed_udp_ports == [],
        # Strict RFC1918 direct-LAN IPv4 & zero-CGNAT predicates
        is_private_bind_address "127.0.0.1",
        is_private_bind_address "192.168.1.130",
        is_private_bind_address "192.168.1.52",
        is_private_bind_address "10.0.0.5",
        is_private_bind_address "172.16.0.10",
        !(is_private_bind_address "100.82.25.30"),
        !(is_private_bind_address "100.106.23.67"),
        !(is_private_bind_address "100.100.103.95"),
        !(is_private_bind_address "0.0.0.0"),
        !(is_private_bind_address "8.8.8.8"),
        !(is_direct_lan_ipv4 "127.0.0.1"),
        !(is_direct_lan_ipv4 "100.106.23.67"),
        !(is_direct_lan_ipv4 "192.168.1.999"),
        # Validator positive & negative checks (fail-closed against CGNAT, tailscale0, duplicates, non-Iroh endpoints)
        onix.testing.assert_ok (_validate_settings_impl base_valid_cfg),
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { cas_bind_address | force = "100.82.25.30" })) "cas_bind_address",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { cas_iroh_bind_address | force = "100.106.23.67" })) "cas_iroh_bind_address",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { cas_iroh_interface | force = "tailscale0" })) "tailscale0",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              base_valid_cfg
              & {
                cas_peers | force = [
                  {
                    host = "britton-mac-pro",
                    address = "100.106.23.67",
                    transport = "iroh-only",
                    cache_endpoint = "iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
                    iroh_port = 7781,
                    role = "builder",
                    capabilities = ["aarch64-linux"],
                  },
                ],
              }
            )
          )
          "RFC1918",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              base_valid_cfg
              & {
                cas_peers | force = [
                  {
                    host = "britton-mac-pro",
                    address = "192.168.1.52",
                    transport = "iroh-only",
                    cache_endpoint = "http://192.168.1.52:7780",
                    iroh_port = 7781,
                    role = "builder",
                    capabilities = ["aarch64-linux"],
                  },
                ],
              }
            )
          )
          "cache_endpoint",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              base_valid_cfg
              & {
                builders | force = [
                  { host = "britton-mac-pro", address = "100.106.23.67", role = "builder" },
                ],
              }
            )
          )
          "RFC1918",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { rustc_wrapper_bin | force = "mantle-rustc-wrapper" }))
          "rustc_wrapper_bin",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_valid_cfg & { rustc_wrapper_bin | force = "/run/current-system/sw/bin/nix-store" }))
          "rustc_wrapper_bin",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              base_valid_cfg
              & {
                remote_builders | force = [
                  {
                    host = "britton-desktop",
                    address = "100.82.25.30",
                    transport = "iroh-only",
                    endpoint = "iroh://28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
                    iroh_port = 7781,
                    systems = ["x86_64-linux"],
                    max_jobs = 8,
                    priority = 1,
                    role = "builder",
                  },
                  {
                    host = "britton-mac-pro",
                    address = "192.168.1.52",
                    transport = "iroh-only",
                    endpoint = "iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
                    iroh_port = 7781,
                    systems = ["aarch64-linux"],
                    max_jobs = 8,
                    priority = 1,
                    role = "builder",
                  },
                ],
              }
            )
          )
          "RFC1918",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              base_valid_cfg
              & {
                remote_builders | force = [
                  {
                    host = "britton-desktop",
                    address = "192.168.1.252",
                    transport = "ssh",
                    endpoint = "iroh://28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
                    iroh_port = 7781,
                    systems = ["x86_64-linux", "aarch64-linux"],
                    max_jobs = 8,
                    priority = 1,
                    role = "builder",
                  },
                ],
              }
            )
          )
          "iroh-only",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              base_valid_cfg
              & {
                remote_builders | force = [
                  {
                    host = "britton-desktop",
                    address = "192.168.1.252",
                    transport = "iroh-only",
                    endpoint = "iroh://28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
                    iroh_port = 7781,
                    systems = ["x86_64-linux"],
                    max_jobs = 8,
                    priority = 1,
                    role = "builder",
                  },
                ],
              }
            )
          )
          "aarch64-linux",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
