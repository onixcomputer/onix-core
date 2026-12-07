# Prewarm deploy closures: evaluate and pre-build the interactive hosts'
# system closures in the background, so `onix-deploy <host>` finds the closure
# in the store and only copies and switches.
#
# prewarm britton-desktop --\
# prewarm aspen3 -----------+-> all hosts reported (merge all) -> summarize
# prewarm britton-air ------/
#
# The three prewarms are independent, so the graph fans them out. The host's
# Lattice config gives this workflow one process slot, which runs them one at
# a time: three concurrent evaluations of this flake would not fit the
# service's memory budget, and Nix builds already share max-jobs.
#
# Each prewarm reports its own outcome as JSON and exits 0, so the merge always
# receives all three; `speculative-prewarm --summarize` fails the run when any
# host failed. NixOS hosts build locally with remote builders disabled and stay
# GC-rooted until their next prewarm; britton-air (aarch64-darwin) cannot
# build here, so its derivation is instantiated and rooted for the Mac's deploy.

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
let shell = fun config_node_id config_command config_timeout => {
  node_id = config_node_id,
  kind = "shell",
  command = config_command,
  cwd = [],
  env = [],
  timeout_secs = config_timeout,
  pipe_stdin = true,
} in

# A cold toplevel build can take most of an hour; the leaf's own timeout
# (SPECULATIVE_PREWARM_TIMEOUT) fires first so the node still reports.
let prewarm_timeout = 7500 in
let summarize_timeout = 60 in
(
{
  meta = {
    name = "prewarm-closures",
    description = "Evaluate and pre-build britton-desktop, aspen3 and britton-air closures for fast onix-deploy switches",
    created = "2026-12-07T00:00:00Z",
    modified = "2026-12-07T00:00:00Z",
  },
  nodes = [
    { id = 0, label = "prewarm britton-desktop", x = 0, y = 0 } & shell_ports 0,
    { id = 1, label = "prewarm aspen3", x = 0, y = 8 } & shell_ports 10,
    { id = 2, label = "prewarm britton-air", x = 0, y = 16 } & shell_ports 20,
    {
      id = 3,
      label = "all hosts reported",
      x = 28,
      y = 8,
      input_ports = [
        { id = 30, label = "britton-desktop", type_tag = "any" },
        { id = 31, label = "aspen3", type_tag = "any" },
        { id = 32, label = "britton-air", type_tag = "any" },
      ],
      output_ports = [ { id = 33, label = "merged", type_tag = "any" } ],
    },
    { id = 4, label = "summarize", x = 56, y = 8 } & shell_ports 40,
  ],
  edges = [
    { source = 1, target = 30 },
    { source = 11, target = 31 },
    { source = 21, target = 32 },
    { source = 33, target = 40 },
  ],
  configs = [
    shell 0 "speculative-prewarm --host britton-desktop --kind nixos" prewarm_timeout,
    shell 1 "speculative-prewarm --host aspen3 --kind nixos" prewarm_timeout,
    shell 2 "speculative-prewarm --host britton-air --kind darwin" prewarm_timeout,
    {
      node_id = 3,
      kind = "merge",
      command = "",
      cwd = [],
      env = [],
      timeout_secs = 0,
      pipe_stdin = false,
      merge_policy = "all",
      merge_required_inputs = ["britton-desktop", "aspen3", "britton-air"],
    },
    shell 4 "speculative-prewarm --summarize" summarize_timeout,
  ],
}
) | Workflow
