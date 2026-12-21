# Shift-left odd-parity Molten Raft voter topology contracts.
#
# Prevents even-node split-brain / quorum traps (e.g. 2 or 4 voters),
# empty/whitespace voter IDs, malformed LAN IPv4 addresses or Ed25519
# EndpointIds, and duplicate voter IDs, LAN IPv4 addresses, or Ed25519
# EndpointIds at `nickel eval` time before any generation is built or deployed.
let fleet = import "fleet-contracts.ncl" in

let _is_valid_raft_voter_count = fun count =>
  std.is_number count && std.number.is_integer count && (count == 3 || count == 5)
in

let _is_valid_voter_id = fun id =>
  std.is_string id && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" id
in

let _validate_raft_voter_topology = fun nodes =>
  if !(std.is_record nodes) then
    'Error { message = "raft voter topology must be a record of voter nodes" }
  else
    let voter_names = std.record.fields nodes in
    let voter_count = std.array.length voter_names in
    let voter_vals = std.record.values nodes in
    if !(_is_valid_raft_voter_count voter_count) then
      'Error {
        message = "raft voter topology requires an odd number >= 3 (3 or 5) of voters (even-node quorum trap forbidden), got %{std.to_string voter_count}",
      }
    else if voter_names |> std.array.any (fun id => !(_is_valid_voter_id id)) then
      'Error {
        message = "raft voter topology voter IDs must match ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ (empty or whitespace voter IDs are forbidden)",
      }
    else if voter_vals
    |> std.array.any (fun n =>
      !(std.is_record n)
      || !(std.record.has_field "lan_ipv4" n)
      || !(fleet.is_direct_lan_ipv4 n.lan_ipv4)
    ) then
      'Error {
        message = "raft voter topology requires a valid RFC1918 direct LAN lan_ipv4 for every voter",
      }
    else if voter_vals
    |> std.array.any (fun n =>
      !(std.record.has_field "endpoint_id" n)
      || !(fleet.is_lower_hex64 n.endpoint_id)
    ) then
      'Error {
        message = "raft voter topology requires a valid 64-lowercase-hex endpoint_id for every voter",
      }
    else
      let voter_ips = voter_vals |> std.array.map (fun n => n.lan_ipv4) in
      let voter_ids = voter_vals |> std.array.map (fun n => n.endpoint_id) in
      if fleet.has_duplicates voter_names then
        'Error { message = "raft voter topology must not contain duplicate voter IDs" }
      else if fleet.has_duplicates voter_ips then
        'Error { message = "raft voter topology lan_ipv4 addresses must be distinct" }
      else if fleet.has_duplicates voter_ids then
        'Error { message = "raft voter topology endpoint_id values must be distinct" }
      else
        'Ok
in

let _validate_raft_voter_id_list = fun ids =>
  if !(std.is_array ids) then
    'Error { message = "raft voter id list must be an array of distinct voter IDs" }
  else
    let count = std.array.length ids in
    if !(_is_valid_raft_voter_count count) then
      'Error {
        message = "raft voter id list requires an odd number >= 3 (3 or 5) of voters (even-node quorum trap forbidden), got %{std.to_string count}",
      }
    else if ids |> std.array.any (fun id => !(_is_valid_voter_id id)) then
      'Error {
        message = "raft voter id list entries must match ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ (empty or whitespace voter IDs are forbidden)",
      }
    else if fleet.has_duplicates ids then
      'Error { message = "raft voter id list must not contain duplicate voter IDs" }
    else
      'Ok
in

let _OddParityVoterTopology = fun onix =>
  std.contract.Sequence [
    { _ : fleet.VoterNode onix },
    std.contract.from_validator _validate_raft_voter_topology,
  ]
in

let _OddParityVoterIdList =
  std.contract.from_validator _validate_raft_voter_id_list
in

{
  is_valid_raft_voter_count = _is_valid_raft_voter_count,
  is_valid_voter_id = _is_valid_voter_id,
  validate_raft_voter_topology = _validate_raft_voter_topology,
  validate_raft_voter_id_list = _validate_raft_voter_id_list,
  OddParityVoterTopology = _OddParityVoterTopology,
  OddParityVoterIdList = _OddParityVoterIdList,
}
