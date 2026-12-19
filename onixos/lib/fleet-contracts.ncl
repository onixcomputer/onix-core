# Shared fleet, Renews NNTP/Iroh, and Kiln Molten Raft contracts and helpers
# for OnixOS service modules (`renews-iroh.ncl`, `swarm-news.ncl`,
# `kiln-fleet-cluster.ncl`, `kiln-fleet-coordinator.ncl`).
#
# Centralizes structurally identical record contracts (`JoinRequestsConfig`,
# `VoterNode`, `BotConfig`), network/identity predicates (`is_direct_lan_ipv4`,
# `is_lower_hex64`, `is_hex64`, `extract_port`, `is_loopback_addr_port`,
# `is_addr_port`), formatting/quoting helpers (`nu_quote`, `toml_str`,
# `shell_arg`, `format_peer_list`), and canonical 3-node Raft voter defaults.

let credentials = import "credentials.ncl" in

let _nu_quote : String -> String = fun s =>
  let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
  "\"%{escaped}\""
in

let _toml_str : String -> String = fun s =>
  let escaped =
    s
    |> std.string.replace "\\" "\\\\"
    |> std.string.replace "\"" "\\\""
    |> std.string.replace "\n" "\\n"
    |> std.string.replace "\r" "\\r"
    |> std.string.replace "\t" "\\t"
  in
  "\"%{escaped}\""
in

let _shell_arg : String -> String = fun word =>
  if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
    word
  else
    let escaped = std.string.replace "'" "'\\''" word in
    "'%{escaped}'"
in

let _is_direct_lan_ipv4 = fun address =>
  std.is_string address
  && address != "0.0.0.0"
  && !(std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}$" address)
  && (
    std.string.is_match "^192\\.168\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
    || std.string.is_match "^10\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
    || std.string.is_match "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
  )
in

let _is_lower_hex64 = fun v =>
  std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
in

let _is_hex64 = fun v =>
  std.is_string v && std.string.is_match "^[0-9a-fA-F]{64}$" v
in

let _is_bot_name = fun v =>
  std.is_string v && std.string.is_match "^[A-Za-z0-9._-]+$" v
in

let _extract_port = fun addr =>
  let parts = std.string.split ":" addr in
  let port_str = std.array.last parts in
  if std.string.is_match "^[1-9][0-9]{0,4}$" port_str then
    let p = std.string.to_number port_str in
    if p >= 1 && p <= 65535 then p else 0
  else
    0
in

let _is_loopback_addr_port = fun v =>
  std.is_string v
  && (
    std.string.is_match "^127\\.0\\.0\\.1:[1-9][0-9]{0,4}$" v
    || std.string.is_match "^\\[::1\\]:[1-9][0-9]{0,4}$" v
  )
  && _extract_port v > 0
in

let _is_addr_port = fun v =>
  std.is_string v
  && !(std.string.is_match "^0\\.0\\.0\\.0:" v)
  && std.string.is_match "^.+:[1-9][0-9]{0,4}$" v
  && _extract_port v > 0
in

let _DirectLanIpv4 = std.contract.from_predicate _is_direct_lan_ipv4 in
let _LowerHex64 = std.contract.from_predicate _is_lower_hex64 in
let _Hex64 = std.contract.from_predicate _is_hex64 in
let _LoopbackAddrPort = std.contract.from_predicate _is_loopback_addr_port in
let _AddrPort = std.contract.from_predicate _is_addr_port in
let _LoopbackOnly = std.contract.from_predicate (fun v => v == "127.0.0.1") in
let _IrohOnlyPolicy = std.contract.from_predicate (fun v => v == "iroh_only") in

let _BotConfig = {
  password_file | credentials.NonStoreSecretPath,
}
in

let _JoinRequestsConfig = fun onix default_enable => {
  enable | Bool | default = default_enable,
  per_endpoint_per_hour | onix.PositiveInteger | default = 6,
  global_per_hour | onix.PositiveInteger | default = 60,
  max_pending | onix.PositiveInteger | default = 100,
  ttl_days | onix.PositiveInteger | default = 7,
}
in

let _VoterNode = fun onix => {
  lan_ipv4 | _DirectLanIpv4,
  endpoint_id | _LowerHex64,
  raft_port | onix.Port | default = 9420,
  iroh_rpc_port | onix.Port | default = 9421,
  api_port | onix.Port | default = 8095,
}
in

let _forbidden_secret_fields = [
  "api_token",
  "secret_key",
  "password",
  "private_key",
  "token",
  "signing_key",
  "passwords",
]
in

let _format_peer_list = fun peers_record =>
  let names = peers_record |> std.record.fields |> std.array.sort std.string.compare in
  names
  |> std.array.map (fun name =>
    let id = std.record.get name peers_record in
    "# %{name}\n%{_toml_str id}"
  )
  |> std.string.join ",\n"
in

let _state_dir_basename = fun path =>
  if std.string.is_match "^/var/lib/[^/]+$" path then
    std.array.last (std.string.split "/" path)
  else
    ""
in

let _dedup_strings = fun xs =>
  xs
  |> std.array.fold_left
    (fun acc x => if std.array.elem x acc then acc else acc @ [x])
    []
in

let _has_duplicates = fun xs =>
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

let _is_odd_quorum_size = fun count =>
  std.is_number count && std.number.is_integer count && count >= 3 && (count % 2) == 1
in

let _merge_peer_records = fun primary secondary =>
  let existing_lower =
    primary
    |> std.record.values
    |> std.array.map std.string.lowercase
  in
  let filtered_secondary =
    secondary
    |> std.record.to_array
    |> std.array.filter (fun entry =>
      !(std.record.has_field entry.field primary)
      && !(std.array.elem (std.string.lowercase entry.value) existing_lower)
    )
    |> std.record.from_array
  in
  primary & filtered_secondary
in

let _validate_gossip_bootstrap = fun service_name cfg =>
  let has_self = std.record.has_field "self_endpoint_id" cfg in
  let has_peers = std.record.has_field "gossip_bootstrap_peers" cfg in
  let peers = if has_peers then cfg.gossip_bootstrap_peers else {} in
  let peer_vals = std.record.values peers in
  let bad_peer_ids = peer_vals |> std.array.filter (fun id => !(_is_hex64 id)) in
  let lower_peer_ids = peer_vals |> std.array.map std.string.lowercase in
  let peer_count = std.array.length lower_peer_ids in
  let self_lower =
    if has_self && std.is_string cfg.self_endpoint_id then
      std.string.lowercase cfg.self_endpoint_id
    else
      ""
  in
  let ha_mode =
    if std.record.has_field "ha_replication" cfg then cfg.ha_replication else false
  in
  if has_self && !(_is_hex64 cfg.self_endpoint_id) then
    'Error { message = "%{service_name} self_endpoint_id must be a 64-hex Ed25519 endpoint id" }
  else if std.array.length bad_peer_ids > 0 then
    'Error { message = "%{service_name} gossip_bootstrap_peers values must be 64-hex Ed25519 endpoint ids" }
  else if _has_duplicates lower_peer_ids then
    'Error { message = "%{service_name} gossip_bootstrap_peers endpoint ids must be distinct" }
  else if peer_count > 0 && !(cfg.gossip_enable) then
    'Error { message = "%{service_name} gossip_bootstrap_peers requires gossip_enable = true" }
  else if has_self && std.array.elem self_lower lower_peer_ids then
    'Error { message = "%{service_name} gossip_bootstrap_peers must not include self_endpoint_id (zero self-only SPOF)" }
  else if ha_mode && !(cfg.gossip_enable) then
    'Error { message = "%{service_name} ha_replication requires gossip_enable = true" }
  else if ha_mode && !has_self then
    'Error { message = "%{service_name} ha_replication requires self_endpoint_id to prevent self-only SPOF" }
  else if ha_mode && peer_count < 2 then
    'Error { message = "%{service_name} ha_replication requires at least 2 distinct remote gossip_bootstrap_peers (>= 3 total hosts to survive single-node loss)" }
  else
    'Ok
in

let _known_fleet_voters = {
  britton-desktop = {
    lan_ipv4 = "192.168.1.252",
    endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
    raft_port = 9420,
    iroh_rpc_port = 9421,
    api_port = 8095,
  },
  aspen1 = {
    lan_ipv4 = "192.168.1.239",
    endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
    raft_port = 9420,
    iroh_rpc_port = 9421,
    api_port = 8096,
  },
  aspen2 = {
    lan_ipv4 = "192.168.1.130",
    endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
    raft_port = 9420,
    iroh_rpc_port = 9421,
    api_port = 8096,
  },
  aspen3 = {
    lan_ipv4 = "192.168.1.132",
    endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
    raft_port = 9420,
    iroh_rpc_port = 9421,
    api_port = 8095,
  },
}
in

let _default_cluster_nodes = {
  britton-desktop = _known_fleet_voters.britton-desktop,
  aspen1 = _known_fleet_voters.aspen1,
  aspen3 = _known_fleet_voters.aspen3,
}
in

let _ha_cluster_nodes_aspen2 = {
  britton-desktop = _known_fleet_voters.britton-desktop,
  aspen2 = _known_fleet_voters.aspen2,
  aspen3 = _known_fleet_voters.aspen3,
}
in

let _default_extra_iroh_peers = {
  "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa" = "aspen2",
}
in

let _default_swarm_replication_peers = {
  aspen1 = "3fe4286bc15b7dd1ff002cd61d74e2ef4752914d72dee28d9855da3978c10b6d",
  aspen2 = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
  aspen3 = "0ce1b3d2b06fc83fc41107d536bf810a323f1aa6d829910a6ef0f86fc36d4e7b",
  britton-desktop = "b4350ab53a20549ef67c715eb1ba1d92723ee43dea17d39e64b86737bfa4ee25",
}
in

{
  # Quoting & formatting helpers
  nu_quote = _nu_quote,
  toml_str = _toml_str,
  shell_arg = _shell_arg,
  format_peer_list = _format_peer_list,
  state_dir_basename = _state_dir_basename,
  dedup_strings = _dedup_strings,
  has_duplicates = _has_duplicates,
  merge_peer_records = _merge_peer_records,
  validate_gossip_bootstrap = _validate_gossip_bootstrap,

  # Predicates
  is_direct_lan_ipv4 = _is_direct_lan_ipv4,
  is_lower_hex64 = _is_lower_hex64,
  is_hex64 = _is_hex64,
  is_bot_name = _is_bot_name,
  extract_port = _extract_port,
  is_loopback_addr_port = _is_loopback_addr_port,
  is_addr_port = _is_addr_port,
  is_odd_quorum_size = _is_odd_quorum_size,

  # Scalar contracts
  DirectLanIpv4 = _DirectLanIpv4,
  LowerHex64 = _LowerHex64,
  Hex64 = _Hex64,
  LoopbackAddrPort = _LoopbackAddrPort,
  AddrPort = _AddrPort,
  LoopbackOnly = _LoopbackOnly,
  IrohOnlyPolicy = _IrohOnlyPolicy,

  # Shared structural record contracts
  BotConfig = _BotConfig,
  JoinRequestsConfig = _JoinRequestsConfig,
  VoterNode = _VoterNode,

  # Canonical constants & defaults
  forbidden_secret_fields = _forbidden_secret_fields,
  known_fleet_voters = _known_fleet_voters,
  default_cluster_nodes = _default_cluster_nodes,
  ha_cluster_nodes_aspen2 = _ha_cluster_nodes_aspen2,
  default_extra_iroh_peers = _default_extra_iroh_peers,
  default_swarm_replication_peers = _default_swarm_replication_peers,
}
