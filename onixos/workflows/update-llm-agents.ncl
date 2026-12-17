# Typed 12-node Lattice Nickel DAG for Zero-Nix Mantle Coding Agent Updates
# (`agy`, `antigravity`, `claude`, `codex`, `omp`).
#
# Import & run with:
#   lattice import onixos/workflows/update-llm-agents.ncl
#   lattice run update-llm-agents
#
# DAG topology:
#   Node 0  : Discover latest upstream release manifests (discover.nu)
#   Node 1  : Condition (UPDATES_AVAILABLE=true vs false)
#   Node 2  : Validate / lock versions.ncl (lock-versions.nu)
#   Nodes 3..7 (5 parallel arms — Mantle zero-Nix build & smoke verification):
#     3: antigravity-cli (agy)
#     4: antigravity-hub (antigravity)
#     5: claude-code (claude)
#     6: codex (codex)
#     7: omp (omp)
#   Node 8  : Merge(collect) all 5 parallel Mantle build/smoke arms
#   Node 9  : Sync/verify onixos/tests.ncl & emit PASS.ok sentinel (sync-catalog.nu)
#   Node 10 : Condition (UPDATER_VERDICT=PASS vs FAIL)
#   Node 11 : File capability gate reading PASS.ok from root `llm_agents_updater`
let repo_dir = "/home/brittonr/git/onix-core" in
let onixos_lib = "/home/brittonr/git/onixos/lib" in
let out_root = "/tmp/onixos-llm-agents-updater" in

let base_node_config = {
  node_id | default = 0,
  kind | default = "shell",
  runtime_kind | default = "shell",
  runtime_key | default = "default",
  effect_policy | default = "",
  cache_policy | default = "",
  retry_policy | default = "",
  artifact_policy | default = "",
  command | default = "",
  cwd | default = [],
  env | default = [],
  secret_env | default = [],
  http_method | default = "",
  url | default = "",
  headers | default = [],
  body | default = [],
  file_operation | default = "",
  file_path | default = "",
  file_content | default = [],
  overwrite | default = false,
  allowed_roots | default = [],
  image_path | default = "",
  image_allowed_roots | default = [],
  image_max_bytes | default = 0,
  agent_target | default = "",
  agent_prompt | default = "",
  agent_prompt_file | default = [],
  agent_output_mode | default = "",
  agent_model_hint | default = [],
  agent_tool_policy | default = "",
  agent_context_refs | default = [],
  agent_cwd | default = [],
  agent_session | default = [],
  condition_branches | default = [],
  merge_policy | default = "",
  merge_required_inputs | default = [],
  subworkflow_name | default = "",
  subworkflow_input_mappings | default = [],
  subworkflow_output_mappings | default = [],
  approval | default = [],
  timeout_secs | default = 300,
  pipe_stdin | default = false,
}
in

let make_shell = fun id dir cmd secs =>
  base_node_config
  & {
    node_id = id,
    kind = "shell",
    runtime_kind = "shell",
    runtime_key = "default",
    command = cmd,
    cwd = [dir],
    timeout_secs = secs,
  }
in

let make_condition = fun id key true_val false_val =>
  base_node_config
  & {
    node_id = id,
    kind = "condition",
    runtime_kind = "condition",
    runtime_key = "default",
    condition_branches = [
      { label = "pass", predicate = "contains:%{key}=%{true_val}" },
      { label = "fail", predicate = "contains:%{key}=%{false_val}" },
    ],
    timeout_secs = 30,
  }
in

let make_merge = fun id inputs =>
  base_node_config
  & {
    node_id = id,
    kind = "merge",
    runtime_kind = "merge",
    runtime_key = "default",
    merge_policy = "collect",
    merge_required_inputs = inputs,
    timeout_secs = 30,
  }
in

let make_pass_gate = fun id =>
  base_node_config
  & {
    node_id = id,
    kind = "file",
    runtime_kind = "",
    runtime_key = "",
    file_operation = "read",
    file_path = "PASS.ok",
    allowed_roots = ["llm_agents_updater"],
    timeout_secs = 30,
  }
in

let env_setup = "let repo = ($env.ONIX_CORE_REPO? | default \"%{repo_dir}\"); let olib = ($env.ONIXOS_LIB? | default \"%{onixos_lib}\"); let out = ($env.LLM_AGENTS_OUT? | default \"%{out_root}\")" in

let discover_cmd =
  "nu -c '%{env_setup}; ^nu --no-config-file ($repo | path join \"onixos/tools/llm-agents-updater/discover.nu\") --repo $repo --out-dir $out --force-build'"
in
let lock_cmd =
  "nu -c '%{env_setup}; ^nu --no-config-file ($repo | path join \"onixos/tools/llm-agents-updater/lock-versions.nu\") --repo $repo --out-dir $out'"
in
let arm_cmd = fun pkg extra =>
  "nu -c '%{env_setup}; ^nu --no-config-file ($repo | path join \"onixos/tools/llm-agents-updater/build-and-smoke.nu\") --pkg %{pkg} --repo $repo --state-dir ($out | path join \"mantle-state-%{pkg}\") --store ($out | path join \"mantle-store\") --out-dir $out%{extra}'"
in
let sync_cmd =
  "nu -c '%{env_setup}; ^nu --no-config-file ($repo | path join \"onixos/tools/llm-agents-updater/sync-catalog.nu\") --repo $repo --onixos-lib $olib --out-dir $out'"
in

{
  meta = {
    name = "update-llm-agents",
    description = "Typed 12-node zero-Nix Lattice DAG discovering upstream coding-agent releases (agy, antigravity, claude, codex, omp), validating versions.ncl, building & smoke-testing via Mantle in parallel, and gating on onixos/tests.ncl.",
    created = "2026-12-17T23:25:00+00:00",
    modified = "2026-12-17T23:25:00+00:00",
  },
  nodes = [
    { id = 0, label = "Discover Upstream Agent Releases", x = 0, y = 0, input_ports = [{ id = 0, label = "stdin", type_tag = "string" }], output_ports = [{ id = 1, label = "stdout", type_tag = "string" }, { id = 2, label = "stderr", type_tag = "string" }, { id = 3, label = "exit", type_tag = "exitcode" }] },
    { id = 1, label = "Gate Updates Available", x = 260, y = 0, input_ports = [{ id = 4, label = "value", type_tag = "any" }], output_ports = [{ id = 5, label = "pass", type_tag = "any" }, { id = 6, label = "fail", type_tag = "any" }] },
    { id = 2, label = "Validate & Lock versions.ncl", x = 520, y = 0, input_ports = [{ id = 7, label = "stdin", type_tag = "string" }], output_ports = [{ id = 8, label = "stdout", type_tag = "string" }, { id = 9, label = "stderr", type_tag = "string" }, { id = 10, label = "exit", type_tag = "exitcode" }] },
    { id = 3, label = "Mantle Build & Smoke: antigravity-cli (agy)", x = 800, y = -240, input_ports = [{ id = 11, label = "stdin", type_tag = "string" }], output_ports = [{ id = 12, label = "stdout", type_tag = "string" }, { id = 13, label = "stderr", type_tag = "string" }, { id = 14, label = "exit", type_tag = "exitcode" }] },
    { id = 4, label = "Mantle Build & Smoke: antigravity-hub", x = 800, y = -120, input_ports = [{ id = 15, label = "stdin", type_tag = "string" }], output_ports = [{ id = 16, label = "stdout", type_tag = "string" }, { id = 17, label = "stderr", type_tag = "string" }, { id = 18, label = "exit", type_tag = "exitcode" }] },
    { id = 5, label = "Mantle Build & Smoke: claude-code", x = 800, y = 0, input_ports = [{ id = 19, label = "stdin", type_tag = "string" }], output_ports = [{ id = 20, label = "stdout", type_tag = "string" }, { id = 21, label = "stderr", type_tag = "string" }, { id = 22, label = "exit", type_tag = "exitcode" }] },
    { id = 6, label = "Mantle Build & Smoke: codex", x = 800, y = 120, input_ports = [{ id = 23, label = "stdin", type_tag = "string" }], output_ports = [{ id = 24, label = "stdout", type_tag = "string" }, { id = 25, label = "stderr", type_tag = "string" }, { id = 26, label = "exit", type_tag = "exitcode" }] },
    { id = 7, label = "Mantle Build & Smoke: omp", x = 800, y = 240, input_ports = [{ id = 27, label = "stdin", type_tag = "string" }], output_ports = [{ id = 28, label = "stdout", type_tag = "string" }, { id = 29, label = "stderr", type_tag = "string" }, { id = 30, label = "exit", type_tag = "exitcode" }] },
    { id = 8, label = "Collect All 5 Agent Build Arms", x = 1120, y = 0, input_ports = [{ id = 31, label = "agy", type_tag = "any" }, { id = 32, label = "hub", type_tag = "any" }, { id = 33, label = "claude", type_tag = "any" }, { id = 34, label = "codex", type_tag = "any" }, { id = 35, label = "omp", type_tag = "any" }], output_ports = [{ id = 36, label = "merged", type_tag = "any" }] },
    { id = 9, label = "Verify onixos/tests.ncl & Emit PASS.ok", x = 1380, y = 0, input_ports = [{ id = 37, label = "stdin", type_tag = "string" }], output_ports = [{ id = 38, label = "stdout", type_tag = "string" }, { id = 39, label = "stderr", type_tag = "string" }, { id = 40, label = "exit", type_tag = "exitcode" }] },
    { id = 10, label = "Gate Updater Verdict (PASS vs FAIL)", x = 1640, y = 0, input_ports = [{ id = 41, label = "value", type_tag = "any" }], output_ports = [{ id = 42, label = "pass", type_tag = "any" }, { id = 43, label = "fail", type_tag = "any" }] },
    { id = 11, label = "Verify PASS.ok via Capability Root", x = 1900, y = 0, input_ports = [{ id = 44, label = "trigger", type_tag = "any" }], output_ports = [{ id = 45, label = "content", type_tag = "string" }, { id = 46, label = "metadata", type_tag = "json" }, { id = 47, label = "bytes_written", type_tag = "string" }] },
  ],
  edges = [
    { source = 1, target = 4 },
    { source = 5, target = 7 },
    { source = 8, target = 11 },
    { source = 8, target = 15 },
    { source = 8, target = 19 },
    { source = 8, target = 23 },
    { source = 8, target = 27 },
    { source = 12, target = 31 },
    { source = 16, target = 32 },
    { source = 20, target = 33 },
    { source = 24, target = 34 },
    { source = 28, target = 35 },
    { source = 36, target = 37 },
    { source = 38, target = 41 },
    { source = 42, target = 44 },
  ],
  configs = [
    make_shell 0 repo_dir discover_cmd 120,
    make_condition 1 "UPDATES_AVAILABLE" "true" "false",
    make_shell 2 repo_dir lock_cmd 180,
    make_shell 3 repo_dir (arm_cmd "antigravity-cli" "") 300,
    make_shell 4 repo_dir (arm_cmd "antigravity-hub" "") 600,
    make_shell 5 repo_dir (arm_cmd "claude-code" "") 300,
    make_shell 6 repo_dir (arm_cmd "codex" "") 300,
    make_shell 7 repo_dir (arm_cmd "omp" "") 300,
    make_merge 8 ["agy", "hub", "claude", "codex", "omp"],
    make_shell 9 repo_dir sync_cmd 180,
    make_condition 10 "UPDATER_VERDICT" "PASS" "FAIL",
    make_pass_gate 11,
  ],
  triggers = [],
}
