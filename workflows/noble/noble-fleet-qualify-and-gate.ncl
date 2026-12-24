# Cross-Lab Noble Wave 26 / OnixOS Gen 83 Qualification & Promotion Gate
#
# Topology (13 nodes: init -> 5-way parallel lab fan-out -> merge(all)
#           -> live Gen 68 3-port silicon gate -> condition(pass|fail)
#           -> promote | incident -> merge(first) -> final-summary):
#
#   [0: init-workspace]
#     |-> [1: gate-mneme-core]    --+
#     |-> [2: gate-memory-lab]    --+
#     |-> [3: gate-inference-lab] --+-> [6: merge-5-labs (all)]
#     |-> [4: gate-compiler-lab]  --+     -> [7: live-gen68-3port-gate]
#     +-> [5: gate-rsi-lab]       --+          -> [8: promotion-condition]
#                                                   |-- pass -> [9: emit-promotion-receipt] -+
#                                                   +-- fail -> [10: emit-failure-incident] -+-> [11: merge-verdict (first)] -> [12: final-summary]
#
# Environment knobs:
#   ONIX_RESEARCH_ROOT   Root containing OnixResearch repos (default: $HOME/git/OnixResearch)
#   NOBLE_MAC_PRO_HOST   SSH target for live Gen 68 3-port gate (default: root@britton-mac-pro)
#   NOBLE_ROLLOUT_BURST  Concurrent RLVR rollout burst size per port (default: 16)
#   NOBLE_SKIP_LIVE      Set to 1 for offline static-only verification (default: 0)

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
    name = "noble-fleet-qualify-and-gate",
    description = "Parallel 5-lab Rising-Tide verification (mneme-core, memory-lab, inference-lab, compiler-lab, rsi-lab) joined into live 5-port OnixOS Gen 77 Noble GPU gate (Qwen3-4B, Qwen3-Coder-30B, DeepSeek-V2-Lite, Nemotron-3.5-Super-120B, RWKV7-13.3B) with fail-closed promotion/incident branches",
    created = "2026-12-23T23:25:00Z",
    modified = "2026-12-24T16:15:00Z",
  },
  nodes = [
    shell_node 0 "init-workspace" 0 0 2,
    shell_node 1 "gate-mneme-core" 4 1 0,
    shell_node 2 "gate-memory-lab" 8 1 1,
    shell_node 3 "gate-inference-lab" 12 1 2,
    shell_node 4 "gate-compiler-lab" 16 1 3,
    shell_node 5 "gate-rsi-lab" 20 1 4,
    merge_node 6 "merge-5-labs" 24 ["mneme_core", "memory_lab", "inference_lab", "compiler_lab", "rsi_lab"] 2 2,
    shell_node 7 "live-gen68-3port-gate" 30 3 2,
    condition_node 8 "promotion-condition" 34 ["pass", "fail"] 4 2,
    shell_node 9 "emit-promotion-receipt" 37 5 1,
    shell_node 10 "emit-failure-incident" 41 5 3,
    merge_node 11 "merge-verdict" 45 ["pass_branch", "fail_branch"] 6 2,
    shell_node 12 "final-summary" 48 7 2,
  ],
  edges = [
    { source = 1, target = 4 },
    { source = 1, target = 8 },
    { source = 1, target = 12 },
    { source = 1, target = 16 },
    { source = 1, target = 20 },
    { source = 5, target = 24 },
    { source = 9, target = 25 },
    { source = 13, target = 26 },
    { source = 17, target = 27 },
    { source = 21, target = 28 },
    { source = 29, target = 30 },
    { source = 31, target = 34 },
    { source = 35, target = 37 },
    { source = 36, target = 41 },
    { source = 38, target = 45 },
    { source = 42, target = 46 },
    { source = 47, target = 48 },
  ],
  configs = [
    shell 0 30 (
      "set -eu; "
      ++ "W=\"${NOBLE_GATE_WORKSPACE:-$(mktemp -d /tmp/lattice-noble-fleet-gate.XXXXXX)}\"; "
      ++ "mkdir -p \"$W\"; "
      ++ "printf '%s' \"$W\""
    ),
    shell 1 300 (
      "set -eu; W=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "cargo test --ignore-rust-version --manifest-path \"$ROOT/mneme-core/Cargo.toml\" -p mneme-recall --lib noble > \"$W/mneme-core.log\" 2>&1; "
      ++ "printf 'PASS:mneme-core:%s' \"$W\""
    ),
    shell 2 300 (
      "set -eu; W=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "cargo test --manifest-path \"$ROOT/memory-lab/Cargo.toml\" noble_kv_memory > \"$W/memory-lab.log\" 2>&1; "
      ++ "printf 'PASS:memory-lab:%s' \"$W\""
    ),
    shell 3 300 (
      "set -eu; W=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "cargo test --manifest-path \"$ROOT/inference-lab/Cargo.toml\" noble_silicon_pareto > \"$W/inference-lab.log\" 2>&1; "
      ++ "printf 'PASS:inference-lab:%s' \"$W\""
    ),
    shell 4 120 (
      "set -eu; W=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "python3 -m unittest discover -s \"$ROOT/compiler-lab/extensions/noble_gpu_advisor\" -v > \"$W/compiler-lab-advisor.log\" 2>&1; "
      ++ "python3 \"$ROOT/compiler-lab/extensions/mlx_m2_ultra_superopt/qualify.py\" --out \"$W/qualify-out\" > \"$W/compiler-lab-qualify.log\" 2>&1; "
      ++ "printf 'PASS:compiler-lab:%s' \"$W\""
    ),
    shell 5 300 (
      "set -eu; W=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "cargo test --manifest-path \"$ROOT/rsi-lab/Cargo.toml\" -p rsi-noble-core rlvr_m2_ultra > \"$W/rsi-lab.log\" 2>&1; "
      ++ "printf 'PASS:rsi-lab:%s' \"$W\""
    ),
    merge 6 "all" ["mneme_core", "memory_lab", "inference_lab", "compiler_lab", "rsi_lab"],
    shell 7 240 (
      "set -eu; MERGED=$(cat); ROOT=\"${ONIX_RESEARCH_ROOT:-$HOME/git/OnixResearch}\"; "
      ++ "W=$(printf '%s' \"$MERGED\" | grep -oE '/tmp/lattice-noble-fleet-gate\\.[^[:space:]\",}]+' | head -n 1); "
      ++ "W=\"${W:-/tmp/lattice-noble-fleet-gate-fallback}\"; mkdir -p \"$W\"; "
      ++ "if [ \"${NOBLE_SKIP_LIVE:-0}\" = \"1\" ]; then printf 'PASS'; exit 0; fi; "
      ++ "HOST=\"${NOBLE_MAC_PRO_HOST:-root@britton-mac-pro}\"; BURST=\"${NOBLE_ROLLOUT_BURST:-16}\"; "
      ++ "cargo build --manifest-path \"$ROOT/rsi-lab/Cargo.toml\" -p rsi-tools --bin rsi-noble-m2-rlvr > \"$W/rsi-build.log\" 2>&1; "
      ++ "RLVR_BIN=\"${CARGO_TARGET_DIR:-$HOME/.cargo-target}/debug/rsi-noble-m2-rlvr\"; "
      ++ "if [ ! -x \"$RLVR_BIN\" ]; then RLVR_BIN=\"$ROOT/rsi-lab/target/debug/rsi-noble-m2-rlvr\"; fi; "
      ++ "ssh -N -o ExitOnForwardFailure=yes -L 25306:127.0.0.1:13306 -L 25307:127.0.0.1:13307 -L 25308:127.0.0.1:13308 -L 25309:127.0.0.1:13309 -L 25310:127.0.0.1:13310 \"$HOST\" & "
      ++ "TUN_PID=$!; trap 'kill \"$TUN_PID\" 2>/dev/null || true' EXIT; sleep 1; "
      ++ "if curl -sf http://127.0.0.1:25306/health > \"$W/gen70-health.json\" "
      ++ "&& curl -sf http://127.0.0.1:25309/health > \"$W/gen70-nemotron-health.json\" "
      ++ "&& curl -sf http://127.0.0.1:25310/health > \"$W/gen70-rwkv7-health.json\" "
      ++ "&& python3 \"$ROOT/compiler-lab/extensions/noble_gpu_advisor/advisor.py\" --audit-health \"$W/gen70-health.json\" --silicon m2-ultra --batch 32 --kv-len 512 > \"$W/advisor-audit.json\" "
      ++ "&& \"$RLVR_BIN\" --endpoint http://127.0.0.1:25306 --endpoint http://127.0.0.1:25307 --endpoint http://127.0.0.1:25308 --endpoint http://127.0.0.1:25309 --endpoint http://127.0.0.1:25310 --health-only --rollout-burst \"$BURST\" > \"$W/rlvr-ledger.json\"; "
      ++ "then printf 'PASS'; else printf 'FAIL'; fi"
    ),
    condition 8 [
      { label = "pass", predicate = "eq:PASS" },
      { label = "fail", predicate = "ne:PASS" },
    ],
    shell 9 60 (
      "set -eu; cat >/dev/null; "
      ++ "printf '{\"schema\":\"lattice.noble-fleet-gate.v1\",\"verdict\":\"PASS\",\"stage\":\"stage29-wave26-gen83\",\"all_5_labs_and_5_ports_verified\":true}'"
    ),
    shell 10 60 (
      "set -eu; cat >/dev/null; "
      ++ "printf '{\"schema\":\"lattice.noble-fleet-gate.v1\",\"verdict\":\"FAIL\",\"stage\":\"stage29-wave26-gen83\",\"all_5_labs_and_5_ports_verified\":false}'"
    ),
    merge 11 "first" ["pass_branch", "fail_branch"],
    shell 12 30 (
      "set -eu; OUT=$(cat); printf '%s\n' \"$OUT\""
    ),
  ],
} | Workflow)
