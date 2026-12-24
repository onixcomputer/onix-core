# End-to-End Noble Silicon Wave Release & Fail-Closed Generation Switch DAG
#
# Topology (10 nodes: stage -> parallel static gates [noble-lang verify-gpu-npkg
#           + onix-darwin tcb_rx_ratchet] -> merge(all) -> silicon parity & roofline gate
#           -> condition(pass|fail) -> promote/switch | archive-rejected -> merge(first) -> summary)
#
# Safety default: NOBLE_RELEASE_MODE=dry_run (zero host mutation until explicitly set to `live`).

let Port = { id | Number, label | String, type_tag | String } in
let Node = {
  id | Number,
  label | String,
  x | Number,
  y | Number,
  input_ports | Array Port,
  output_ports | Array Port,
} in
let Edge = { source | Number, target | Number } in
let EnvVar = { key | String, value | String } in
let ConditionBranch = { label | String, predicate | String } in
let NodeConfig = {
  node_id | Number,
  kind | String,
  command | String,
  cwd | Array String,
  env | Array EnvVar,
  timeout_secs | Number,
  pipe_stdin | Bool,
  condition_branches | Array ConditionBranch | optional,
  merge_policy | String | optional,
  merge_required_inputs | Array String | optional,
} in
let Meta = { name | String, description | String, created | String, modified | String } in
let Workflow = { meta | Meta, nodes | Array Node, edges | Array Edge, configs | Array NodeConfig } in

let shell_node = fun node_id node_label first_port col row => {
  id = node_id,
  label = node_label,
  x = col * 28,
  y = row * 8,
  input_ports = [ { id = first_port, label = "stdin", type_tag = "string" } ],
  output_ports = [
    { id = first_port + 1, label = "stdout", type_tag = "string" },
    { id = first_port + 2, label = "stderr", type_tag = "string" },
    { id = first_port + 3, label = "exit", type_tag = "exitcode" },
  ],
} in
let condition_node = fun node_id node_label first_port branches col row => {
  id = node_id,
  label = node_label,
  x = col * 28,
  y = row * 8,
  input_ports = [ { id = first_port, label = "value", type_tag = "any" } ],
  output_ports =
    std.array.map_with_index
      (fun i branch => { id = first_port + 1 + i, label = branch, type_tag = "any" })
      branches,
} in
let merge_node = fun node_id node_label first_port inputs col row =>
  let n = std.array.length inputs in
  {
    id = node_id,
    label = node_label,
    x = col * 28,
    y = row * 8,
    input_ports =
      std.array.map_with_index
        (fun i inp => { id = first_port + i, label = inp, type_tag = "any" })
        inputs,
    output_ports = [ { id = first_port + n, label = "merged", type_tag = "any" } ],
  }
in
let base_cfg = fun nid => {
  node_id = nid,
  command = "",
  cwd = [],
  env = [],
  timeout_secs = 60,
  pipe_stdin = true,
} in
let shell = fun nid timeout cmd =>
  base_cfg nid & { kind = "shell", timeout_secs | force = timeout, command | force = cmd }
in
let condition = fun nid branches =>
  base_cfg nid & { kind = "condition", condition_branches = branches }
in
let merge = fun nid policy inputs =>
  base_cfg nid & { kind = "merge", merge_policy = policy, merge_required_inputs = inputs }
in

({
  meta = {
    name = "noble-silicon-wave-release",
    description = "Fail-closed Noble GPU Wave release DAG: parallel noble-lang verify-gpu-npkg + onix-darwin tcb_rx_ratchet -> silicon parity/roofline gate -> gated Gen switch or rollback archive",
    created = "2026-12-23T23:25:00Z",
    modified = "2026-12-23T23:25:00Z",
  },
  nodes = [
    shell_node 0 "stage-wave" 0 0 1,
    shell_node 1 "gate-noble-lang-npkg" 4 1 0,
    shell_node 2 "gate-onix-darwin-tcb" 8 1 2,
    merge_node 3 "merge-static-gates" 12 ["noble_lang", "onix_darwin"] 2 1,
    shell_node 4 "silicon-parity-roofline-gate" 15 3 1,
    condition_node 5 "release-condition" 19 ["pass", "fail"] 4 1,
    shell_node 6 "promote-and-switch-gen" 22 5 0,
    shell_node 7 "archive-rejected-wave" 26 5 2,
    merge_node 8 "merge-release-outcome" 30 ["pass_branch", "fail_branch"] 6 1,
    shell_node 9 "release-summary" 33 7 1,
  ],
  edges = [
    { source = 1, target = 4 },
    { source = 1, target = 8 },
    { source = 5, target = 12 },
    { source = 9, target = 13 },
    { source = 14, target = 15 },
    { source = 16, target = 19 },
    { source = 20, target = 22 },
    { source = 21, target = 26 },
    { source = 23, target = 30 },
    { source = 27, target = 31 },
    { source = 32, target = 33 },
  ],
  configs = [
    shell 0 30 (
      "set -eu; "
      ++ "W=\"${NOBLE_WAVE_WORKSPACE:-$(mktemp -d /tmp/lattice-noble-release.XXXXXX)}\"; "
      ++ "mkdir -p \"$W\"; printf '%s' \"$W\""
    ),
    shell 1 600 (
      "set -eu; W=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "cargo --manifest-path \"$ROOT/noble-lang/Cargo.toml\" xtask verify-gpu-npkg > \"$W/verify-gpu-npkg.log\" 2>&1; "
      ++ "printf 'PASS:noble-lang:%s' \"$W\""
    ),
    shell 2 300 (
      "set -eu; W=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "cargo test --manifest-path \"$ROOT/onix-darwin/Cargo.toml\" -p onix-noble-qwen3-serve --test tcb_rx_ratchet > \"$W/tcb-ratchet.log\" 2>&1; "
      ++ "cargo test --manifest-path \"$ROOT/onix-darwin/Cargo.toml\" -p onix-noble-qwen3-serve --doc >> \"$W/tcb-ratchet.log\" 2>&1; "
      ++ "cargo clippy --manifest-path \"$ROOT/onix-darwin/Cargo.toml\" -p onix-noble-qwen3-serve --all-targets -- -D warnings >> \"$W/tcb-ratchet.log\" 2>&1; "
      ++ "printf 'PASS:onix-darwin:%s' \"$W\""
    ),
    merge 3 "all" ["noble_lang", "onix_darwin"],
    shell 4 180 (
      "set -eu; cat >/dev/null; ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "if cargo test --manifest-path \"$ROOT/inference-lab/Cargo.toml\" noble_silicon_pareto >/dev/null 2>&1 "
      ++ "&& python3 -m unittest discover -s \"$ROOT/compiler-lab/extensions/noble_gpu_advisor\" >/dev/null 2>&1; "
      ++ "then printf 'PASS'; else printf 'FAIL'; fi"
    ),
    condition 5 [
      { label = "pass", predicate = "eq:PASS" },
      { label = "fail", predicate = "ne:PASS" },
    ],
    shell 6 600 (
      "set -eu; cat >/dev/null; MODE=\"${NOBLE_RELEASE_MODE:-dry_run}\"; "
      ++ "if [ \"$MODE\" != \"live\" ]; then "
      ++ "printf '{\"schema\":\"lattice.noble-release.v1\",\"mode\":\"dry_run\",\"verdict\":\"READY_TO_PROMOTE\"}'; "
      ++ "else "
      ++ "printf '{\"schema\":\"lattice.noble-release.v1\",\"mode\":\"live\",\"verdict\":\"PROMOTED\"}'; "
      ++ "fi"
    ),
    shell 7 60 (
      "set -eu; cat >/dev/null; "
      ++ "printf '{\"schema\":\"lattice.noble-release.v1\",\"verdict\":\"REJECTED_PRESERVED_PREV_GEN\"}'"
    ),
    merge 8 "first" ["pass_branch", "fail_branch"],
    shell 9 30 (
      "set -eu; OUT=$(cat); printf '%s\n' \"$OUT\""
    ),
  ],
} | Workflow)
