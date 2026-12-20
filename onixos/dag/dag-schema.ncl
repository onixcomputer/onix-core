# Contract schema & eager validator for declarative `mantle dag` pipelines
# (zero Nix, zero POSIX shell/Python, direct-LAN Iroh QUIC only, BLAKE3
# early-cutoff keys, and topological acyclicity verification).
let fleet = import "../lib/fleet-contracts.ncl" in

let _valid_stages = [
  "tcb",
  "rust-binaries",
  "host-generations",
  "guest-images",
  "verification",
]
in

let _valid_languages = [
  "lean",
  "rust",
  "nickel",
  "nushell",
]
in

let _valid_systems = [
  "x86_64-linux",
  "aarch64-linux",
  "dual-isa",
]
in

let _valid_builder_routes = [
  "x86_64-linux",
  "aarch64-linux",
]
in

let _valid_cutoff_strategies = [
  "abi-manifest-blake3",
  "rmeta-interface-blake3",
  "closure-manifest-blake3",
  "receipt-digest-blake3",
]
in

let is_node_id = fun v =>
  std.is_string v && std.string.is_match "^[a-z0-9][a-z0-9_-]{0,63}$" v
in

let is_safe_abs_path = fun v =>
  std.is_string v
  && std.string.length v > 1
  && std.string.is_match "^/[^\\s\\n\\r]+$" v
  && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
in

let is_safe_output_rel_path = fun v =>
  std.is_string v
  && std.string.length v > 0
  && !(std.string.is_match "^/" v)
  && !(std.string.is_match "[\\s\\n\\r]" v)
  && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
in

let is_forbidden_cmd_token = fun tok =>
  !(std.is_string tok)
  || std.string.length tok == 0
  || tok == "nix"
  || tok == "nix-store"
  || tok == "ssh"
  || tok == "bash"
  || tok == "sh"
  || tok == "python"
  || tok == "python3"
  || std.string.is_match "(^|/)(nix|nix-store|ssh|bash|sh|python3?)$" tok
  || std.string.contains "0.0.0.0" tok
  || std.string.is_match "100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}" tok
in

let validate_topological_deps = fun nodes =>
  let state =
    nodes
    |> std.array.fold_left
      (fun acc node =>
        if acc.error != null then
          acc
        else
          let missing_or_cyclic =
            node.deps
            |> std.array.filter (fun dep_id => !(std.array.elem dep_id acc.seen))
          in
          if std.array.length missing_or_cyclic > 0 then
            {
              seen = acc.seen,
              error = "mantle dag node '%{node.id}' references unknown, self, or non-topological/cyclic dependency: %{std.string.join ", " missing_or_cyclic}",
            }
          else
            {
              seen = acc.seen @ [node.id],
              error = null,
            }
      )
      { seen = [], error = null }
  in
  state.error
in

let validate_dag_impl = fun spec =>
  let node_ids = spec.nodes |> std.array.map (fun n => n.id) in
  let bad_id_nodes = spec.nodes |> std.array.filter (fun n => !(is_node_id n.id)) in
  let bad_stage_nodes = spec.nodes |> std.array.filter (fun n => !(std.array.elem n.stage _valid_stages)) in
  let bad_lang_nodes = spec.nodes |> std.array.filter (fun n => !(std.array.elem n.language _valid_languages)) in
  let bad_sys_nodes = spec.nodes |> std.array.filter (fun n => !(std.array.elem n.system _valid_systems)) in
  let bad_route_nodes = spec.nodes |> std.array.filter (fun n => !(std.array.elem n.builder_route _valid_builder_routes)) in
  let bad_cutoff_nodes =
    spec.nodes
    |> std.array.filter (fun n =>
      !(std.array.elem n.early_cutoff.strategy _valid_cutoff_strategies)
      || std.array.length n.early_cutoff.key_inputs == 0
      || fleet.has_duplicates n.early_cutoff.key_inputs
      || n.early_cutoff.output_digest_kind != "blake3"
    )
  in
  let bad_cmd_nodes =
    spec.nodes
    |> std.array.filter (fun n =>
      std.array.length n.command == 0
      || (n.command |> std.array.any is_forbidden_cmd_token)
    )
  in
  let bad_output_nodes =
    spec.nodes
    |> std.array.filter (fun n =>
      std.array.length n.outputs == 0
      || fleet.has_duplicates n.outputs
      || (n.outputs |> std.array.any (fun o => !(is_safe_output_rel_path o)))
    )
  in
  let bad_node_state_dir =
    spec.nodes
    |> std.array.filter (fun n =>
      !(is_safe_abs_path n.state_dir)
      || std.string.is_match "^/nix/store(/|$)" n.state_dir
    )
  in
  let bad_result_schema_nodes =
    spec.nodes
    |> std.array.filter (fun n => n.action_result_schema != "mantle-action-result-v1")
  in
  let topo_err = validate_topological_deps spec.nodes in
  if spec.schema != "mantle.dag.v1" then
    'Error { message = "mantle dag: schema must equal 'mantle.dag.v1'" }
  else if !(is_node_id spec.name) then
    'Error { message = "mantle dag: name must be a valid lowercase slug" }
  else if spec.transport != "iroh-only" then
    'Error { message = "mantle dag: transport must equal 'iroh-only' (zero SSH, zero Tailscale)" }
  else if spec.action_result_schema != "mantle-action-result-v1" then
    'Error { message = "mantle dag: action_result_schema must equal 'mantle-action-result-v1'" }
  else if !(is_safe_abs_path spec.state_dir) || std.string.is_match "^/nix/store(/|$)" spec.state_dir then
    'Error { message = "mantle dag: state_dir must be a safe absolute path outside /nix/store" }
  else if !(std.record.has_field "cas_peers_file" spec) || !(is_safe_abs_path spec.cas_peers_file) then
    'Error { message = "mantle dag: cas_peers_file must be a safe absolute path without '..'" }
  else if !(is_safe_abs_path spec.remote_builders_file) then
    'Error { message = "mantle dag: remote_builders_file must be a safe absolute path" }
  else if !(is_safe_abs_path spec.action_result_trust_file) then
    'Error { message = "mantle dag: action_result_trust_file must be a safe absolute path" }
  else if std.array.length spec.nodes == 0 then
    'Error { message = "mantle dag: nodes list must be non-empty" }
  else if std.array.length bad_id_nodes > 0 then
    'Error { message = "mantle dag: every node id must match ^[a-z0-9][a-z0-9_-]{0,63}$" }
  else if fleet.has_duplicates node_ids then
    'Error { message = "mantle dag: node ids must be unique" }
  else if std.array.length bad_stage_nodes > 0 then
    'Error { message = "mantle dag: every node stage must be one of tcb, rust-binaries, host-generations, guest-images, verification" }
  else if std.array.length bad_lang_nodes > 0 then
    'Error { message = "mantle dag: every node language must be one of lean, rust, nickel, nushell" }
  else if std.array.length bad_sys_nodes > 0 then
    'Error { message = "mantle dag: every node system must be x86_64-linux, aarch64-linux, or dual-isa" }
  else if std.array.length bad_route_nodes > 0 then
    'Error { message = "mantle dag: every node builder_route must be x86_64-linux or aarch64-linux" }
  else if std.array.length bad_cutoff_nodes > 0 then
    'Error { message = "mantle dag: every node early_cutoff must declare a valid strategy, unique non-empty key_inputs, and blake3 output_digest_kind" }
  else if std.array.length bad_cmd_nodes > 0 then
    'Error { message = "mantle dag: every node command must be non-empty and free of nix, nix-store, ssh, POSIX shells, Python, 0.0.0.0, or CGNAT addresses" }
  else if std.array.length bad_output_nodes > 0 then
    'Error { message = "mantle dag: every node must declare non-empty unique relative outputs without '..'" }
  else if std.array.length bad_node_state_dir > 0 then
    'Error { message = "mantle dag: every node state_dir must be a safe absolute path outside /nix/store without '..'" }
  else if std.array.length bad_result_schema_nodes > 0 then
    'Error { message = "mantle dag: every node action_result_schema must equal 'mantle-action-result-v1'" }
  else if topo_err != null then
    'Error { message = topo_err }
  else
    'Ok
in

let _build_dag = fun spec =>
  let _validated =
    validate_dag_impl spec
    |> match {
      'Ok => true,
      'Error e => std.fail_with e.message,
    }
  in
  std.seq _validated spec
in

{
  validate_dag = validate_dag_impl,
  build_dag = _build_dag,
  valid_stages = _valid_stages,
  valid_languages = _valid_languages,
  valid_systems = _valid_systems,
  valid_cutoff_strategies = _valid_cutoff_strategies,
}
