# Fix before you look: find what broke on this host, stage an isolated
# copy-on-write sandbox, ask a local model for a minimal patch, prove it in the
# sandbox, and leave a Decision Card so the operator can review and press `a` to approve.
#
# probe-failures -> [has failures] -> stage-sandbox -> diagnose-and-patch
#   -> verify-patch -> [proof verified] -> emit-decision-card
#
# Every stage is one atomic leaf CLI installed by
# machines/britton-desktop/speculative-coexec.nix. Stages pass one compact JSON
# context on stdin/stdout, each adding its own object (.failure, .sandbox,
# .diagnosis, .verification). Leaves exit 0 for every verdict and nonzero only
# when they cannot run, so the two condition nodes decide what happens next:
# no fresh failure ends the run after the probe, and an unverified patch ends
# it after verification, which has already removed that sandbox.
#
# Condition predicates match substrings of the compact JSON. JSON escaping
# turns a quote inside any string value into \", so a log line cannot forge
# the `"has_failures":true` or `"proof_status":"verified"` needles.

let Port = { id | Number, label | String, type_tag | String } in
let Node = { id | Number, label | String, x | Number, y | Number, input_ports | Array Port, output_ports | Array Port } in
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
  condition_branches | Array ConditionBranch | default = [],
  merge_policy | String | default = "",
  merge_required_inputs | Array String | default = [],
} in
let Meta = { name | String, description | String, created | String, modified | String } in
let Workflow = { meta | Meta, nodes | Array Node, edges | Array Edge, configs | Array NodeConfig } in

let shell_ports = fun base => {
  input_ports = [ { id = base, label = "stdin", type_tag = "string" } ],
  output_ports = [
    { id = base + 1, label = "stdout", type_tag = "string" },
    { id = base + 2, label = "stderr", type_tag = "string" },
    { id = base + 3, label = "exit", type_tag = "exitcode" },
  ],
} in
let condition_ports = fun base branch => {
  input_ports = [ { id = base, label = "value", type_tag = "any" } ],
  output_ports = [ { id = base + 1, label = branch, type_tag = "any" } ],
} in
let shell = fun config_node_id config_command config_timeout => {
  node_id = config_node_id,
  kind = "shell",
  command = config_command,
  cwd = [],
  env = [],
  timeout_secs = config_timeout,
  pipe_stdin = true,
} in
let condition = fun config_node_id branch_label branch_predicate => {
  node_id = config_node_id,
  kind = "condition",
  command = "",
  cwd = [],
  env = [],
  timeout_secs = 0,
  pipe_stdin = false,
  condition_branches = [ { label = branch_label, predicate = branch_predicate } ],
} in

# Stage budgets in seconds. Probing evaluates the configured flake gates;
# verification evaluates the patched host and builds a failed unit's file.
let probe_timeout = 1200 in
let stage_timeout = 300 in
let diagnose_timeout = 600 in
let verify_timeout = 2700 in
let emit_timeout = 60 in
(
{
  meta = {
    name = "fix-before-you-look",
    description = "Probe host failures, patch one in a CoW sandbox with a local model, verify it, and emit a Decision Card",
    created = "2026-12-07T00:00:00Z",
    modified = "2026-12-07T00:00:00Z",
  },
  nodes = [
    { id = 0, label = "probe-failures", x = 0, y = 0 } & shell_ports 0,
    { id = 1, label = "has failures", x = 28, y = 0 } & condition_ports 10 "failing",
    { id = 2, label = "stage-sandbox", x = 56, y = 0 } & shell_ports 20,
    { id = 3, label = "diagnose-and-patch", x = 84, y = 0 } & shell_ports 30,
    { id = 4, label = "verify-patch", x = 112, y = 0 } & shell_ports 40,
    { id = 5, label = "proof verified", x = 140, y = 0 } & condition_ports 50 "verified",
    { id = 6, label = "emit-decision-card", x = 168, y = 0 } & shell_ports 60,
  ],
  edges = [
    { source = 1, target = 10 },
    { source = 11, target = 20 },
    { source = 21, target = 30 },
    { source = 31, target = 40 },
    { source = 41, target = 50 },
    { source = 51, target = 60 },
  ],
  configs = [
    shell 0 "speculative-probe-failures" probe_timeout,
    condition 1 "failing" "contains:\"has_failures\":true",
    shell 2 "speculative-stage-sandbox" stage_timeout,
    shell 3 "speculative-diagnose" diagnose_timeout,
    shell 4 "speculative-verify" verify_timeout,
    condition 5 "verified" "contains:\"proof_status\":\"verified\"",
    shell 6 "speculative-emit-card" emit_timeout,
  ],
}
) | Workflow
