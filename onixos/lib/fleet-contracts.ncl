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

let _default_cluster_nodes = {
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
  aspen3 = {
    lan_ipv4 = "192.168.1.132",
    endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
    raft_port = 9420,
    iroh_rpc_port = 9421,
    api_port = 8095,
  },
}
in

let _default_extra_iroh_peers = {
  "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa" = "aspen2",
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

  # Predicates
  is_direct_lan_ipv4 = _is_direct_lan_ipv4,
  is_lower_hex64 = _is_lower_hex64,
  is_hex64 = _is_hex64,
  is_bot_name = _is_bot_name,
  extract_port = _extract_port,
  is_loopback_addr_port = _is_loopback_addr_port,
  is_addr_port = _is_addr_port,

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
  default_cluster_nodes = _default_cluster_nodes,
  default_extra_iroh_peers = _default_extra_iroh_peers,
}
