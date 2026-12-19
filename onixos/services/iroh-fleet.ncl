# Zero-Tailscale direct LAN Iroh fleet peer & ALPN registry for OnixOS
# systemd-host machines.
#
# Declares the canonical 5-host Ed25519 EndpointId + direct LAN IPv4 topology
# (`britton-desktop=192.168.1.252`, `aspen1=192.168.1.239`,
# `aspen3=192.168.1.132`, `aspen2=192.168.1.130`,
# `britton-mac-pro=192.168.1.52`) and the 11 canonical Onix
# QUIC ALPNs (`/onix/kiln-rpc/1`, `/onix/kiln-raft/1`, `/onix/mantle-cas/1`,
# `/onix/molten-raft/1`, `/onix/herdr/1`, `/onix/deploy/1`, `/onix/vault/1`,
# `/onix/store-blobs/1`, `/onix/fleet-state/1`, `/onix/verify/1`,
# `/onix/eval-cache/1`).
#
# Emits `/etc/kiln/iroh-fleet.json`, Fish/profile environment exports, and
# LAN UDP firewall rules without any Tailscale dependency or POSIX shell code.
fun onix =>
  let is_direct_lan_ipv4 = fun address =>
    std.is_string address
    && address != "0.0.0.0"
    && !(std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}$" address)
    && (
      std.string.is_match "^192\\.168\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
      || std.string.is_match "^10\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
      || std.string.is_match "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
    )
  in
  let is_lower_hex64 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
  in
  let is_alpn_id = fun v =>
    std.is_string v && std.string.is_match "^/onix/[a-z0-9-]+/[0-9]+$" v
  in
  let is_lan_cidr = fun v =>
    std.is_string v
    && std.string.is_match "^(192\\.168|10\\.[0-9]{1,3}|172\\.(1[6-9]|2[0-9]|3[0-1]))\\.[0-9]{1,3}\\.[0-9]{1,3}/([89]|1[0-9]|2[0-9]|3[0-2])$" v
  in
  let DirectLanIpv4 =
    std.contract.from_predicate is_direct_lan_ipv4
  in
  let LowerHex64 =
    std.contract.from_predicate is_lower_hex64
  in
  let AlpnId =
    std.contract.from_predicate is_alpn_id
  in
  let LanCidr =
    std.contract.from_predicate is_lan_cidr
  in
  let is_valid_port = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1 && v <= 65535
  in
  let FleetPeer = {
    host | onix.NonEmptyString,
    lan_ipv4 | DirectLanIpv4,
    kiln_endpoint_id | LowerHex64,
    mantle_endpoint_id | LowerHex64,
    role | onix.NonEmptyString,
    raft_voter | Bool,
    verify_kvm | Bool | default = false,
    store_blobs_port | onix.Port | default = 9426,
    http_cas_port | onix.Port | optional,
    vault_alpn | AlpnId | default = "/onix/vault/1",
  }
  in
  let AlpnEntry = {
    alpn | AlpnId,
    udp_port | onix.Port,
    service | onix.NonEmptyString,
    description | onix.NonEmptyString,
  }
  in
  let canonical_alpns = [
    "/onix/kiln-rpc/1",
    "/onix/kiln-raft/1",
    "/onix/mantle-cas/1",
    "/onix/molten-raft/1",
    "/onix/herdr/1",
    "/onix/deploy/1",
    "/onix/vault/1",
    "/onix/fleet-state/1",
    "/onix/store-blobs/1",
    "/onix/eval-cache/1",
    "/onix/verify/1",
  ]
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
  let _validate_settings_impl = fun cfg =>
    let hosts = cfg.peers |> std.array.map (fun p => p.host) in
    let ips = cfg.peers |> std.array.map (fun p => p.lan_ipv4) in
    let kiln_ids = cfg.peers |> std.array.map (fun p => p.kiln_endpoint_id) in
    let mantle_ids = cfg.peers |> std.array.map (fun p => p.mantle_endpoint_id) in
    let alpn_names = cfg.alpns |> std.array.map (fun a => a.alpn) in
    let alpn_ports = cfg.alpns |> std.array.map (fun a => a.udp_port) in
    let bad_ip = cfg.peers |> std.array.filter (fun p => !(is_direct_lan_ipv4 p.lan_ipv4)) in
    let bad_kiln_id = cfg.peers |> std.array.filter (fun p => !(is_lower_hex64 p.kiln_endpoint_id)) in
    let bad_mantle_id = cfg.peers |> std.array.filter (fun p => !(is_lower_hex64 p.mantle_endpoint_id)) in
    let bad_peer_port =
      cfg.peers
      |> std.array.filter (fun p =>
        std.record.has_field "store_blobs_port" p && !(is_valid_port p.store_blobs_port)
      )
    in
    let bad_peer_http_cas_port =
      cfg.peers
      |> std.array.filter (fun p =>
        std.record.has_field "http_cas_port" p && !(is_valid_port p.http_cas_port)
      )
    in
    let bad_peer_vault_alpn =
      cfg.peers
      |> std.array.filter (fun p =>
        std.record.has_field "vault_alpn" p && !(is_alpn_id p.vault_alpn)
      )
    in
    let store_blobs_alpn_entries =
      cfg.alpns |> std.array.filter (fun a => a.alpn == "/onix/store-blobs/1")
    in
    let has_store_blobs_alpn = std.array.length store_blobs_alpn_entries > 0 in
    let store_blobs_alpn_port =
      if has_store_blobs_alpn then (std.array.first store_blobs_alpn_entries).udp_port else 9426
    in
    let mismatched_peer_store_blobs_port =
      if !has_store_blobs_alpn then
        []
      else
        cfg.peers
        |> std.array.filter (fun p =>
          std.record.has_field "store_blobs_port" p && p.store_blobs_port != store_blobs_alpn_port
        )
    in
    let bad_alpn = cfg.alpns |> std.array.filter (fun a => !(is_alpn_id a.alpn)) in
    let missing_canonical =
      canonical_alpns
      |> std.array.filter (fun required => !(std.array.elem required alpn_names))
    in
    if std.array.length cfg.peers == 0 then
      'Error { message = "iroh-fleet requires at least one peer" }
    else if std.array.length cfg.alpns == 0 then
      'Error { message = "iroh-fleet requires at least one ALPN entry" }
    else if std.array.length bad_ip > 0 then
      'Error { message = "iroh-fleet requires RFC1918 direct LAN IPv4 addresses (Tailscale CGNAT 100.64.0.0/10 and 0.0.0.0 are forbidden)" }
    else if std.array.length bad_kiln_id > 0 || std.array.length bad_mantle_id > 0 then
      'Error { message = "iroh-fleet EndpointIds must be 64-character lowercase hex Ed25519 keys" }
    else if std.array.length bad_peer_port > 0 then
      'Error { message = "iroh-fleet peer store_blobs_port must be an integer port in 1..=65535" }
    else if std.array.length bad_peer_http_cas_port > 0 then
      'Error { message = "iroh-fleet peer http_cas_port must be an integer port in 1..=65535" }
    else if std.array.length bad_peer_vault_alpn > 0 then
      'Error { message = "iroh-fleet peer vault_alpn must match /onix/<service>/<version>" }
    else if std.array.length bad_alpn > 0 then
      'Error { message = "iroh-fleet ALPN identifiers must match /onix/<service>/<version>" }
    else if std.array.elem 7782 alpn_ports then
      'Error { message = "iroh-fleet forbids UDP port 7782 (reserved by p2p-builder-pool.service)" }
    else if std.record.has_field "store_blobs_port" cfg && !(is_valid_port cfg.store_blobs_port) then
      'Error { message = "iroh-fleet store_blobs_port must be an integer port in 1..=65535" }
    else if has_store_blobs_alpn && std.record.has_field "store_blobs_port" cfg && cfg.store_blobs_port != store_blobs_alpn_port then
      'Error { message = "iroh-fleet store_blobs_port (%{std.to_string cfg.store_blobs_port}) must match /onix/store-blobs/1 ALPN udp_port (%{std.to_string store_blobs_alpn_port})" }
    else if std.array.length mismatched_peer_store_blobs_port > 0 then
      'Error { message = "iroh-fleet peer store_blobs_port must match /onix/store-blobs/1 ALPN udp_port (%{std.to_string store_blobs_alpn_port})" }
    else if std.record.has_field "vault_alpn" cfg && !(is_alpn_id cfg.vault_alpn) then
      'Error { message = "iroh-fleet vault_alpn must match /onix/<service>/<version>" }
    else if has_duplicates hosts then
      'Error { message = "iroh-fleet peer host names must be unique" }
    else if has_duplicates ips then
      'Error { message = "iroh-fleet peer lan_ipv4 addresses must be unique" }
    else if has_duplicates kiln_ids then
      'Error { message = "iroh-fleet peer kiln_endpoint_id values must be unique" }
    else if has_duplicates mantle_ids then
      'Error { message = "iroh-fleet peer mantle_endpoint_id values must be unique" }
    else if has_duplicates alpn_names then
      'Error { message = "iroh-fleet ALPN identifiers must be unique" }
    else if has_duplicates alpn_ports then
      'Error { message = "iroh-fleet ALPN UDP ports must be distinct" }
    else if cfg.require_canonical_alpns && std.array.length missing_canonical > 0 then
      'Error { message = "iroh-fleet missing canonical ALPNs: %{std.string.join ", " missing_canonical}" }
    else if !(is_lan_cidr cfg.lan_subnet) then
      'Error { message = "iroh-fleet lan_subnet must be an RFC1918 CIDR" }
    else if std.record.has_field "lan_interface" cfg && cfg.lan_interface == "tailscale0" then
      'Error { message = "iroh-fleet forbids tailscale0 as lan_interface (zero-Tailscale direct LAN underlay)" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  let find_alpn_port = fun alpns name fallback =>
    let matched = alpns |> std.array.filter (fun a => a.alpn == name) in
    if std.array.length matched > 0 then (std.array.first matched).udp_port else fallback
  in
  let default_peers = [
    {
      host = "britton-desktop",
      lan_ipv4 = "192.168.1.252",
      kiln_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
      mantle_endpoint_id = "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
      role = "coordinator+builder",
      raft_voter = true,
      verify_kvm = true,
      store_blobs_port = 9426,
      vault_alpn = "/onix/vault/1",
    },
    {
      host = "aspen1",
      lan_ipv4 = "192.168.1.239",
      kiln_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
      mantle_endpoint_id = "9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4",
      role = "voter+builder",
      raft_voter = true,
      verify_kvm = true,
      store_blobs_port = 9426,
      http_cas_port = 5000,
      vault_alpn = "/onix/vault/1",
    },
    {
      host = "aspen3",
      lan_ipv4 = "192.168.1.132",
      kiln_endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
      mantle_endpoint_id = "0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71",
      role = "voter+builder",
      raft_voter = true,
      verify_kvm = true,
      store_blobs_port = 9426,
      vault_alpn = "/onix/vault/1",
    },
    {
      host = "aspen2",
      lan_ipv4 = "192.168.1.130",
      kiln_endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
      mantle_endpoint_id = "666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17",
      role = "onixos+builder",
      raft_voter = false,
      verify_kvm = true,
      store_blobs_port = 9426,
      vault_alpn = "/onix/vault/1",
    },
    {
      host = "britton-mac-pro",
      lan_ipv4 = "192.168.1.52",
      kiln_endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
      mantle_endpoint_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
      role = "onixos+builder",
      raft_voter = false,
      verify_kvm = false,
      store_blobs_port = 9426,
      vault_alpn = "/onix/vault/1",
    },
  ]
  in
  let default_alpns = [
    {
      alpn = "/onix/kiln-rpc/1",
      udp_port = 9421,
      service = "kiln-fleet",
      description = "Kiln Fleet authenticated QUIC control-plane RPC",
    },
    {
      alpn = "/onix/kiln-raft/1",
      udp_port = 9420,
      service = "kiln-fleet",
      description = "Kiln Fleet 3-node Molten Raft consensus peer transport",
    },
    {
      alpn = "/onix/mantle-cas/1",
      udp_port = 7781,
      service = "mantle-cas-http",
      description = "Mantle Ed25519-pinned QUIC content-addressed store replication",
    },
    {
      alpn = "/onix/molten-raft/1",
      udp_port = 9422,
      service = "molten-node",
      description = "Molten bounded host execution Raft cohort transport",
    },
    {
      alpn = "/onix/herdr/1",
      udp_port = 9423,
      service = "herdr-kiln",
      description = "Headless herdr session multiplexer over Iroh QUIC",
    },
    {
      alpn = "/onix/deploy/1",
      udp_port = 9424,
      service = "onix-deploy",
      description = "OnixOS generation transfer and remote_ack deployment control",
    },
    {
      alpn = "/onix/vault/1",
      udp_port = 8444,
      service = "aspen-vault",
      description = "Aspen Vault Authority EndpointId-authenticated QUIC secrets transport",
    },
    {
      alpn = "/onix/fleet-state/1",
      udp_port = 9425,
      service = "kiln-fleet",
      description = "Kiln Fleet replicated state and peer capability gossip over Iroh QUIC",
    },
    {
      alpn = "/onix/store-blobs/1",
      udp_port = 9426,
      service = "mantle-cas-http",
      description = "Mantle direct-LAN Iroh QUIC store blob and NAR chunk transfer",
    },
    {
      alpn = "/onix/eval-cache/1",
      udp_port = 9427,
      service = "kiln-eval-cache",
      description = "Distributed OnixOS Nickel/eval cache exchange over Iroh QUIC",
    },
    {
      alpn = "/onix/verify/1",
      udp_port = 9428,
      service = "onix-verify",
      description = "Remote KVM/QEMU OnixOS generation verification runner over Iroh QUIC",
    },
  ]
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/iroh-fleet",
        description = "Canonical 5-host zero-Tailscale direct LAN Ed25519 Iroh EndpointId and ALPN registry emitting /etc/kiln/iroh-fleet.json and LAN UDP firewall rules.",
        categories = ["fleet", "networking", "iroh"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits /etc/kiln/iroh-fleet.json, environment variables, and direct LAN UDP firewall openings for native OnixOS systemd-host machines.",
          },
        ],
      },
      packages = [],
      roles.host =
        {
          lan_subnet
            | doc "Direct RFC1918 LAN CIDR shared by the fleet hosts."
            | LanCidr
            | default
            = "192.168.1.0/24",
          lan_interface
            | doc "Optional physical LAN interface name (e.g. enp191s0) to scope UDP firewall rules; never tailscale0."
            | onix.NonEmptyString
            | optional,
          open_firewall
            | doc "Open direct LAN UDP ports for all registered ALPNs in the host nftables firewall."
            | Bool
            | default
            = true,
          require_canonical_alpns
            | doc "Require all 11 canonical Onix ALPNs (/onix/kiln-rpc/1, /onix/kiln-raft/1, /onix/mantle-cas/1, /onix/molten-raft/1, /onix/herdr/1, /onix/deploy/1, /onix/vault/1, /onix/store-blobs/1, /onix/fleet-state/1, /onix/verify/1, /onix/eval-cache/1)."
            | Bool
            | default
            = true,
          verify_kvm
            | doc "Optional per-host capability override for KVM/QEMU verification support (/onix/verify/1); when unset, derived from the matching peer entry (default false if unlisted)."
            | Bool
            | optional,
          store_blobs_port
            | doc "Optional per-host /onix/store-blobs/1 UDP port (default 9426; must match /onix/store-blobs/1 ALPN udp_port)."
            | onix.Port
            | default
            = 9426,
          vault_alpn
            | doc "Optional canonical Aspen Vault Authority Iroh QUIC ALPN (default /onix/vault/1)."
            | AlpnId
            | default
            = "/onix/vault/1",
          peers
            | doc "Canonical 5-host fleet peers with direct LAN IPv4 addresses and Ed25519 Iroh EndpointIds."
            | Array FleetPeer
            | default
            = default_peers,
          alpns
            | doc "Canonical Onix Iroh QUIC ALPN registry and UDP port allocations."
            | Array AlpnEntry
            | default
            = default_alpns,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let cfg = args.settings | SettingsConsistent in
      let kiln_rpc_port = find_alpn_port cfg.alpns "/onix/kiln-rpc/1" 9421 in
      let kiln_raft_port = find_alpn_port cfg.alpns "/onix/kiln-raft/1" 9420 in
      let mantle_cas_port = find_alpn_port cfg.alpns "/onix/mantle-cas/1" 7781 in
      let vault_port = find_alpn_port cfg.alpns cfg.vault_alpn 8444 in
      let fleet_state_port = find_alpn_port cfg.alpns "/onix/fleet-state/1" 9425 in
      let eval_cache_port = find_alpn_port cfg.alpns "/onix/eval-cache/1" 9427 in
      let verify_port = find_alpn_port cfg.alpns "/onix/verify/1" 9428 in
      let self_peers = cfg.peers |> std.array.filter (fun p => p.host == args.machine_name) in
      let self_peer_verify_kvm =
        if std.array.length self_peers > 0 then (std.array.first self_peers).verify_kvm else false
      in
      let effective_verify_kvm =
        if std.record.has_field "verify_kvm" cfg then cfg.verify_kvm else self_peer_verify_kvm
      in
      let udp_ports = cfg.alpns |> std.array.map (fun a => a.udp_port) in
      let enriched_peers =
        cfg.peers
        |> std.array.map (fun peer =>
          let peer_verify_kvm =
            if peer.host == args.machine_name && std.record.has_field "verify_kvm" cfg then
              cfg.verify_kvm
            else
              peer.verify_kvm
          in
          let peer_http_cas_opt =
            if std.record.has_field "http_cas_port" peer then
              { http_cas_port = peer.http_cas_port }
            else
              {}
          in
          {
            host = peer.host,
            lan_ipv4 = peer.lan_ipv4,
            endpoint_id = peer.kiln_endpoint_id,
            kiln_endpoint_id = peer.kiln_endpoint_id,
            mantle_endpoint_id = peer.mantle_endpoint_id,
            role = peer.role,
            raft_voter = peer.raft_voter,
            verify_kvm = peer_verify_kvm,
            store_blobs_port = peer.store_blobs_port,
            vault_alpn = peer.vault_alpn,
            endpoints = {
              kiln_rpc = "iroh://%{peer.kiln_endpoint_id}@%{peer.lan_ipv4}:%{std.to_string kiln_rpc_port}",
              kiln_raft = "%{peer.lan_ipv4}:%{std.to_string kiln_raft_port}",
              mantle_cas = "iroh://%{peer.mantle_endpoint_id}@%{peer.lan_ipv4}:%{std.to_string mantle_cas_port}",
              vault = "iroh://%{peer.kiln_endpoint_id}@%{peer.lan_ipv4}:%{std.to_string vault_port}",
              fleet_state = "iroh://%{peer.kiln_endpoint_id}@%{peer.lan_ipv4}:%{std.to_string fleet_state_port}",
              store_blobs = "iroh://%{peer.mantle_endpoint_id}@%{peer.lan_ipv4}:%{std.to_string peer.store_blobs_port}",
              eval_cache = "iroh://%{peer.kiln_endpoint_id}@%{peer.lan_ipv4}:%{std.to_string eval_cache_port}",
              verify = "iroh://%{peer.kiln_endpoint_id}@%{peer.lan_ipv4}:%{std.to_string verify_port}",
            },
          }
          & peer_http_cas_opt
        )
      in
      let registry_json =
        std.serialize 'Json {
          schema = "onix.iroh-fleet.v1",
          transport_underlay = "direct-lan-iroh",
          tailscale_required = false,
          host = args.machine_name,
          lan_subnet = cfg.lan_subnet,
          capabilities = {
            verify_kvm = effective_verify_kvm,
            store_blobs_port = cfg.store_blobs_port,
            vault_alpn = cfg.vault_alpn,
          },
          alpns = cfg.alpns,
          peers = enriched_peers,
        }
        ++ "\n"
      in
      let firewall_out =
        if !cfg.open_firewall then
          {}
        else if std.record.has_field "lan_interface" cfg then
          {
            interfaces."%{cfg.lan_interface}" = {
              allowed_tcp_ports = [],
              allowed_udp_ports = udp_ports,
            },
          }
        else
          {
            allowed_tcp_ports = [],
            allowed_udp_ports = udp_ports,
          }
      in
      {
        output.host = {
          environment = {
            ONIX_IROH_FLEET_REGISTRY = "/etc/kiln/iroh-fleet.json",
            ONIX_IROH_UNDERLAY = "direct-lan-iroh",
          },
          files = {
            "kiln/iroh-fleet.json".text = registry_json,
            "fish/conf.d/onixos-iroh-fleet.fish".text = m%"
              # Zero-Tailscale direct LAN Iroh fleet registry path for Fish sessions.
              set -gx ONIX_IROH_FLEET_REGISTRY /etc/kiln/iroh-fleet.json
              set -gx ONIX_IROH_UNDERLAY direct-lan-iroh
            "%,
          },
          firewall = firewall_out,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "iroh-fleet",
              role_name = 'host,
              instance_name = "iroh-fleet",
              machine_name = "aspen2",
              settings = defaults & overrides,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let scoped = run { lan_interface = "enp191s0" } in
      let no_fw = run { open_firewall = false } in
      let registry = sample.files."kiln/iroh-fleet.json".text in
      let parsed_registry = std.deserialize 'Json registry in
      let tailscale_peer = [
        {
          host = "bad-ts",
          lan_ipv4 = "100.110.43.11",
          kiln_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
          mantle_endpoint_id = "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
          role = "bad",
          raft_voter = false,
        },
      ]
      in
      let bad_hex_peer = [
        {
          host = "bad-key",
          lan_ipv4 = "192.168.1.99",
          kiln_endpoint_id = "not-a-64-hex-ed25519-key",
          mantle_endpoint_id = "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
          role = "bad",
          raft_voter = false,
        },
      ]
      in
      let dup_ip_peers = [
        std.array.at 0 default_peers,
        (std.array.at 1 default_peers) & { lan_ipv4 | force = "192.168.1.252" },
      ]
      in
      let plain_cfg = {
        lan_subnet = "192.168.1.0/24",
        open_firewall = true,
        require_canonical_alpns = true,
        peers = default_peers,
        alpns = default_alpns,
      }
      in
      let missing_alpn_list =
        default_alpns |> std.array.filter (fun a => a.alpn != "/onix/deploy/1")
      in
      let missing_new_alpn_list =
        default_alpns |> std.array.filter (fun a => a.alpn != "/onix/vault/1")
      in
      let minimal_peer_out =
        run {
          peers | force = [
            {
              host = "mini-node",
              lan_ipv4 = "192.168.1.201",
              kiln_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
              mantle_endpoint_id = "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
              role = "edge",
              raft_voter = false,
            },
          ],
        }
      in
      let parsed_minimal = std.deserialize 'Json minimal_peer_out.files."kiln/iroh-fleet.json".text in
      let minimal_peer0 = std.array.at 0 parsed_minimal.peers in
      let override_kvm_false_out = run { verify_kvm = false } in
      let parsed_override_kvm = std.deserialize 'Json override_kvm_false_out.files."kiln/iroh-fleet.json".text in
      let override_self_peer =
        std.array.first (parsed_override_kvm.peers |> std.array.filter (fun p => p.host == "aspen2"))
      in
      let default_peer0 = std.array.at 0 parsed_registry.peers in
      let default_aspen1 =
        std.array.first (parsed_registry.peers |> std.array.filter (fun p => p.host == "aspen1"))
      in
      let default_self_peer =
        std.array.first (parsed_registry.peers |> std.array.filter (fun p => p.host == "aspen2"))
      in
      let default_mac_pro =
        std.array.first (parsed_registry.peers |> std.array.filter (fun p => p.host == "britton-mac-pro"))
      in
      let mac_pro_out =
        (
          impl (
            onix.testing.mock_args {
              service = "iroh-fleet",
              role_name = 'host,
              instance_name = "iroh-fleet",
              machine_name = "britton-mac-pro",
              settings = defaults & { lan_interface = "end0" },
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let parsed_mac_pro_registry = std.deserialize 'Json mac_pro_out.files."kiln/iroh-fleet.json".text in
      let colliding_7782_alpns =
        default_alpns
        |> std.array.map (fun a =>
          if a.alpn == "/onix/store-blobs/1" then a & { udp_port | force = 7782 } else a
        )
      in
      let mismatched_peer_blob_port = [
        (std.array.at 0 default_peers) & { store_blobs_port | force = 7781 },
      ]
      in
      let expected_udp_ports = [9421, 9420, 7781, 9422, 9423, 9424, 8444, 9425, 9426, 9427, 9428] in
      [
        # Positive: canonical 5 hosts, LAN IPv4 addresses, Ed25519 EndpointIds, 11 ALPNs (zero 7782 collision!)
        parsed_registry.schema == "onix.iroh-fleet.v1",
        parsed_registry.transport_underlay == "direct-lan-iroh",
        parsed_registry.tailscale_required == false,
        std.array.length parsed_registry.peers == 5,
        std.array.length parsed_registry.alpns == 11,
        !(std.array.elem 7782 expected_udp_ports),
        !(std.array.elem 7782 sample.firewall.allowed_udp_ports),
        default_peer0.endpoint_id == "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
        default_peer0.lan_ipv4 == "192.168.1.252",
        default_peer0.verify_kvm == true,
        default_peer0.store_blobs_port == 9426,
        default_peer0.endpoints.store_blobs == "iroh://28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398@192.168.1.252:9426",
        default_peer0.endpoints.eval_cache == "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9427",
        default_peer0.endpoints.verify == "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9428",
        default_peer0.vault_alpn == "/onix/vault/1",
        default_aspen1.http_cas_port == 5000,
        !(std.record.has_field "http_cas_port" default_peer0),
        default_mac_pro.lan_ipv4 == "192.168.1.52",
        default_mac_pro.kiln_endpoint_id == "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
        default_mac_pro.mantle_endpoint_id == "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
        default_mac_pro.role == "onixos+builder",
        default_mac_pro.raft_voter == false,
        default_mac_pro.verify_kvm == false,
        default_mac_pro.store_blobs_port == 9426,
        default_mac_pro.vault_alpn == "/onix/vault/1",
        default_mac_pro.endpoints.vault == "iroh://9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846@192.168.1.52:8444",
        parsed_mac_pro_registry.capabilities.verify_kvm == false,
        std.array.length parsed_mac_pro_registry.peers == 5,
        parsed_registry.peers |> std.array.all (fun p => p.store_blobs_port == 9426 && p.vault_alpn == "/onix/vault/1"),
        parsed_registry.peers |> std.array.all (fun p => if p.host == "britton-mac-pro" then p.verify_kvm == false else p.verify_kvm == true),
        minimal_peer0.verify_kvm == false,
        minimal_peer0.store_blobs_port == 9426,
        minimal_peer0.vault_alpn == "/onix/vault/1",
        parsed_minimal.capabilities.verify_kvm == false,
        # capabilities.verify_kvm always agrees with peers[self].verify_kvm!
        parsed_registry.capabilities.verify_kvm == true,
        parsed_registry.capabilities.verify_kvm == default_self_peer.verify_kvm,
        parsed_override_kvm.capabilities.verify_kvm == false,
        override_self_peer.verify_kvm == false,
        parsed_registry.capabilities.store_blobs_port == 9426,
        parsed_registry.capabilities.vault_alpn == "/onix/vault/1",
        std.string.contains "\"192.168.1.252\"" registry,
        std.string.contains "\"192.168.1.239\"" registry,
        std.string.contains "\"192.168.1.132\"" registry,
        std.string.contains "\"192.168.1.130\"" registry,
        std.string.contains "\"192.168.1.52\"" registry,
        std.string.contains "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5" registry,
        std.string.contains "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94" registry,
        std.string.contains "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b" registry,
        std.string.contains "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa" registry,
        std.string.contains "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846" registry,
        std.string.contains "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398" registry,
        std.string.contains "9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4" registry,
        std.string.contains "0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71" registry,
        std.string.contains "666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17" registry,
        std.string.contains "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47" registry,
        std.string.contains "\"/onix/kiln-rpc/1\"" registry,
        std.string.contains "\"/onix/kiln-raft/1\"" registry,
        std.string.contains "\"/onix/mantle-cas/1\"" registry,
        std.string.contains "\"/onix/molten-raft/1\"" registry,
        std.string.contains "\"/onix/herdr/1\"" registry,
        std.string.contains "\"/onix/deploy/1\"" registry,
        std.string.contains "\"/onix/vault/1\"" registry,
        std.string.contains "\"/onix/store-blobs/1\"" registry,
        std.string.contains "\"/onix/fleet-state/1\"" registry,
        std.string.contains "\"/onix/verify/1\"" registry,
        std.string.contains "\"/onix/eval-cache/1\"" registry,
        std.string.contains "\"kiln-eval-cache\"" registry,
        std.string.contains "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9421" registry,
        !(std.string.contains "100." registry),
        sample.environment.ONIX_IROH_FLEET_REGISTRY == "/etc/kiln/iroh-fleet.json",
        sample.firewall.allowed_tcp_ports == [],
        sample.firewall.allowed_udp_ports == expected_udp_ports,
        scoped.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        scoped.firewall.interfaces.enp191s0.allowed_udp_ports == expected_udp_ports,
        no_fw.firewall.allowed_udp_ports == [],
        !(std.record.has_field "tailscale0" sample.firewall.interfaces),

        # Positive validator checks
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        is_direct_lan_ipv4 "192.168.1.252",
        is_direct_lan_ipv4 "10.0.0.1",
        is_direct_lan_ipv4 "172.16.0.10",

        # Negative contract checks
        !(is_direct_lan_ipv4 "100.110.43.11"),
        !(is_direct_lan_ipv4 "0.0.0.0"),
        !(is_direct_lan_ipv4 "8.8.8.8"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peers | force = tailscale_peer }))
          "RFC1918 direct LAN IPv4",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peers | force = bad_hex_peer }))
          "64-character lowercase hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peers | force = dup_ip_peers }))
          "lan_ipv4 addresses must be unique",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { alpns | force = missing_alpn_list }))
          "/onix/deploy/1",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { alpns | force = missing_new_alpn_list }))
          "/onix/vault/1",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { alpns | force = colliding_7782_alpns }))
          "forbids UDP port 7782",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { store_blobs_port = 7781 }))
          "must match /onix/store-blobs/1 ALPN udp_port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peers | force = mismatched_peer_blob_port }))
          "must match /onix/store-blobs/1 ALPN udp_port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_alpn = "invalid-alpn" }))
          "vault_alpn must match",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { store_blobs_port = 70000 }))
          "store_blobs_port must be an integer port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lan_interface = "tailscale0" }))
          "forbids tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peers | force = [] }))
          "at least one peer",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
