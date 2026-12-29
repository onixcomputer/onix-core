# Typed Lattice 8-node parallel fail-closed verification DAG for OnixOS Desktop (Mantle-native).
#
# Topology (7 parallel verification arms -> Merge(All) final verdict node):
#   Wave 0 (parallel, read-only):
#     Node 0: eval-onix-desktop       (`mantle eval modules/onix-desktop/onix-desktop.ncl --json`)
#     Node 1: eval-onix-cockpit       (`mantle eval inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl --json`)
#     Node 2: eval-design-tokens      (`mantle eval inventory/home-profiles/brittonr/base/design-tokens.ncl --json`)
#     Node 3: nu-check-onix-menu      (fail-closed `nu --no-config-file --ide-check 10` on `onix-menu.nu`)
#     Node 4: nu-check-onix-keys      (fail-closed `nu --no-config-file --ide-check 10` on `onix-keys.nu`)
#     Node 5: nu-check-onix-theme     (fail-closed `nu --no-config-file --ide-check 10` on `onix-theme.nu`)
#     Node 6: project-desktop-checks  (`mantle workflow project-checks --file modules/onix-desktop/onix-desktop.ncl --json`)
#   Wave 1 (fail-closed barrier):
#     Node 7: verdict-merge-all       (`Merge(All)` requiring all 7 parallel arms to succeed)
#
# Validate with:
#   nickel typecheck workflows/onix-desktop-verify.ncl
#   lattice import --check workflows/onix-desktop-verify.ncl
#   lattice lint --strict --json workflows/onix-desktop-verify.ncl
#   mantle workflow check workflows/onix-desktop-verify.ncl --json
#
# Execute with:
#   mantle workflow run workflows/onix-desktop-verify.ncl --allow-local-effects

let Port = { id | Number, label | String, type_tag | String } in
let Node = {
  id | Number,
  label | String,
  x | Number,
  y | Number,
  input_ports | Array Port,
  output_ports | Array Port,
}
in
let Edge = { source | Number, target | Number } in
let EnvVar = { key | String, value | String } in
let SecretEnvVar = {
  name | String,
  provider | String,
  key | String,
  field | Array String,
  value | optional | Dyn,
}
in
let ConditionBranch = { label | String, predicate | String } in
let SubworkflowInputMapping = { parent_input | String, child_input | String } in
let SubworkflowOutputMapping = { child_output | String, parent_output | String } in
let ApprovalAuthority = {
  profile | String,
  local_actors | Array String,
  accepted_abilities | Array String,
  prohibit_self_approval | Bool,
  delegated_policy_reference | Dyn,
}
in
let ApprovalExpiry = {
  decision_ttl_millis | Number,
  resume_ttl_millis | Number,
  approval_must_be_fresh_at_resume | Bool,
  clock_source | String,
}
in
let ApprovalReason = { required | Bool, identity_bound | Bool, max_bytes | Number } in
let ApprovalResumeValue = { name | String, type_tag | String } in
let ApprovalResume = {
  values | Array ApprovalResumeValue,
  credential_bindings | Array String,
}
in
let ApprovalTerminal = { on_rejection | String, on_expiry | String } in
let ApprovalNodeConfig = {
  gate_id | String,
  safe_summary | String,
  selected_input_ports | Array String,
  required_artifacts | Array String,
  authority | ApprovalAuthority,
  expiry | ApprovalExpiry,
  reason | ApprovalReason,
  resume | ApprovalResume,
  terminal | ApprovalTerminal,
  required_non_claims | Array String,
}
in
let NodeConfig = {
  node_id | Number,
  kind | String,
  runtime_kind | String,
  runtime_key | String,
  effect_policy | String,
  cache_policy | String,
  retry_policy | String,
  artifact_policy | String,
  command | String,
  cwd | Array String,
  env | Array EnvVar,
  secret_env | Array SecretEnvVar,
  http_method | String,
  url | String,
  headers | Array EnvVar,
  body | Array String,
  file_operation | String,
  file_path | String,
  file_content | Array String,
  overwrite | Bool,
  allowed_roots | Array String,
  image_path | String,
  image_allowed_roots | Array String,
  image_max_bytes | Number,
  agent_target | String,
  agent_prompt | String,
  agent_prompt_file | Array String,
  agent_output_mode | String,
  agent_model_hint | Array String,
  agent_tool_policy | String,
  agent_context_refs | Array String,
  agent_cwd | Array String,
  agent_session | Array String,
  condition_branches | Array ConditionBranch | default = [],
  merge_policy | String | default = "",
  merge_required_inputs | Array String | default = [],
  subworkflow_name | String | default = "",
  subworkflow_input_mappings | Array SubworkflowInputMapping | default = [],
  subworkflow_output_mappings | Array SubworkflowOutputMapping | default = [],
  approval | Array ApprovalNodeConfig | default = [],
  timeout_secs | Number,
  pipe_stdin | Bool,
}
in
let TriggerInputBinding = {
  input_label | String,
  source_kind | String,
  source_name | String,
  type_tag | String,
  required | Bool,
}
in
let Trigger = {
  id | String,
  workflow_name | String,
  enabled | Bool,
  kind | String,
  webhook_method | String,
  webhook_path | String,
  webhook_content_types | Array String,
  auth_kind | String,
  auth_provider | String,
  auth_key | String,
  auth_field | Array String,
  auth_header | String,
  schedule_interval_secs | Number,
  schedule_next_run_epoch_ms | Number,
  schedule_missed_run_policy | String,
  input_bindings | Array TriggerInputBinding,
  overlap_policy | String,
  idempotency_policy | String,
  idempotency_json_pointer | String,
}
in
let Meta = { name | String, description | String, created | String, modified | String } in
let Workflow = {
  meta | Meta,
  nodes | Array Node,
  edges | Array Edge,
  configs | Array NodeConfig,
  triggers | Array Trigger,
}
in

let make_arm_node = fun node_id node_label base_port lane => {
  id = node_id,
  label = node_label,
  x = 0,
  y = lane * 140,
  input_ports = [
    { id = base_port, label = "stdin", type_tag = "string" },
  ],
  output_ports = [
    { id = base_port + 1, label = "stdout", type_tag = "string" },
    { id = base_port + 2, label = "stderr", type_tag = "string" },
    { id = base_port + 3, label = "exit", type_tag = "exitcode" },
  ],
}
in

let make_merge_all_node = fun node_id node_label base_port input_labels =>
  let input_count = std.array.length input_labels in
  {
    id = node_id,
    label = node_label,
    x = 420,
    y = 350,
    input_ports =
      std.array.map_with_index
        (fun i port_label => { id = base_port + i, label = port_label, type_tag = "any" })
        input_labels,
    output_ports = [
      { id = base_port + input_count, label = "verdict", type_tag = "any" },
    ],
  }
in

let make_exec = fun id cmd timeout => {
  node_id = id,
  kind = "shell",
  runtime_kind = "shell",
  runtime_key = "default",
  effect_policy = "process",
  cache_policy = "disabled",
  retry_policy = "none",
  artifact_policy = "metadata-only",
  command = cmd,
  cwd = [],
  env = [],
  secret_env = [],
  http_method = "",
  url = "",
  headers = [],
  body = [],
  file_operation = "",
  file_path = "",
  file_content = [],
  overwrite = false,
  allowed_roots = [],
  image_path = "",
  image_allowed_roots = [],
  image_max_bytes = 0,
  agent_target = "",
  agent_prompt = "",
  agent_prompt_file = [],
  agent_output_mode = "",
  agent_model_hint = [],
  agent_tool_policy = "",
  agent_context_refs = [],
  agent_cwd = [],
  agent_session = [],
  condition_branches = [],
  merge_policy = "",
  merge_required_inputs = [],
  subworkflow_name = "",
  subworkflow_input_mappings = [],
  subworkflow_output_mappings = [],
  approval = [],
  timeout_secs = timeout,
  pipe_stdin = false,
}
in

let make_merge_all = fun id req_inputs => {
  node_id = id,
  kind = "merge",
  runtime_kind = "merge",
  runtime_key = "default",
  effect_policy = "pure",
  cache_policy = "disabled",
  retry_policy = "none",
  artifact_policy = "metadata-only",
  command = "",
  cwd = [],
  env = [],
  secret_env = [],
  http_method = "",
  url = "",
  headers = [],
  body = [],
  file_operation = "",
  file_path = "",
  file_content = [],
  overwrite = false,
  allowed_roots = [],
  image_path = "",
  image_allowed_roots = [],
  image_max_bytes = 0,
  agent_target = "",
  agent_prompt = "",
  agent_prompt_file = [],
  agent_output_mode = "",
  agent_model_hint = [],
  agent_tool_policy = "",
  agent_context_refs = [],
  agent_cwd = [],
  agent_session = [],
  condition_branches = [],
  merge_policy = "all",
  merge_required_inputs = req_inputs,
  subworkflow_name = "",
  subworkflow_input_mappings = [],
  subworkflow_output_mappings = [],
  approval = [],
  timeout_secs = 0,
  pipe_stdin = false,
}
in

let eval_desktop_cmd =
  "exec -- 'mantle' 'eval' 'modules/onix-desktop/onix-desktop.ncl' '--json'"
in
let eval_cockpit_cmd =
  "exec -- 'mantle' 'eval' 'inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl' '--json'"
in
let eval_tokens_cmd =
  "exec -- 'mantle' 'eval' 'inventory/home-profiles/brittonr/base/design-tokens.ncl' '--json'"
in
let nu_check_menu_cmd =
  "exec -- 'nu' '--no-config-file' '-c' 'let f = \"inventory/home-profiles/brittonr/noctalia/cockpit/onix-menu.nu\"; if not ($f | path exists) { print -e $\"missing: ($f)\"; exit 1 }; let r = (^nu --no-config-file --ide-check 10 $f | complete); if $r.exit_code != 0 { print -e $r.stderr; exit 1 }; let rows = ($r.stdout | lines | where { |l| ($l | str trim | is-not-empty) } | each { |l| $l | from json }); if ($rows | is-empty) { print -e $\"empty ide-check output for ($f)\"; exit 1 }; let d = ($rows | where type == \"diagnostic\"); if ($d | length) > 0 { print -e ($d | to json); exit 1 }; { file: $f, hints: ($rows | length), diagnostics: 0, ok: true } | to json'"
in
let nu_check_keys_cmd =
  "exec -- 'nu' '--no-config-file' '-c' 'let f = \"inventory/home-profiles/brittonr/noctalia/cockpit/onix-keys.nu\"; if not ($f | path exists) { print -e $\"missing: ($f)\"; exit 1 }; let r = (^nu --no-config-file --ide-check 10 $f | complete); if $r.exit_code != 0 { print -e $r.stderr; exit 1 }; let rows = ($r.stdout | lines | where { |l| ($l | str trim | is-not-empty) } | each { |l| $l | from json }); if ($rows | is-empty) { print -e $\"empty ide-check output for ($f)\"; exit 1 }; let d = ($rows | where type == \"diagnostic\"); if ($d | length) > 0 { print -e ($d | to json); exit 1 }; { file: $f, hints: ($rows | length), diagnostics: 0, ok: true } | to json'"
in
let nu_check_theme_cmd =
  "exec -- 'nu' '--no-config-file' '-c' 'let f = \"inventory/home-profiles/brittonr/noctalia/onix-theme/onix-theme.nu\"; if not ($f | path exists) { print -e $\"missing: ($f)\"; exit 1 }; let r = (^nu --no-config-file --ide-check 10 $f | complete); if $r.exit_code != 0 { print -e $r.stderr; exit 1 }; let rows = ($r.stdout | lines | where { |l| ($l | str trim | is-not-empty) } | each { |l| $l | from json }); if ($rows | is-empty) { print -e $\"empty ide-check output for ($f)\"; exit 1 }; let d = ($rows | where type == \"diagnostic\"); if ($d | length) > 0 { print -e ($d | to json); exit 1 }; { file: $f, hints: ($rows | length), diagnostics: 0, ok: true } | to json'"
in
let project_checks_cmd =
  "exec -- 'mantle' 'workflow' 'project-checks' '--file' 'modules/onix-desktop/onix-desktop.ncl' '--json'"
in

let merge_inputs = [
  "eval_onix_desktop",
  "eval_onix_cockpit",
  "eval_design_tokens",
  "nu_check_onix_menu",
  "nu_check_onix_keys",
  "nu_check_onix_theme",
  "project_desktop_checks",
]
in

(
  {
    meta = {
      name = "onix-desktop-verify",
      description = "Typed Lattice parallel fail-closed verification DAG for the Mantle-native OnixOS desktop contracts (onix-desktop.ncl, onix-cockpit.ncl, design-tokens.ncl), pure-Nushell Cockpit & theme tooling (onix-menu.nu, onix-keys.nu, onix-theme.nu), and colocated project-checks projection, joined at a Merge(All) verdict barrier.",
      created = "2026-12-28T21:25:00+00:00",
      modified = "2026-12-28T21:46:00+00:00",
    },
    nodes = [
      make_arm_node 0 "Arm 0: Evaluate modules/onix-desktop/onix-desktop.ncl" 0 0,
      make_arm_node 1 "Arm 1: Evaluate onix-cockpit.ncl" 4 1,
      make_arm_node 2 "Arm 2: Evaluate design-tokens.ncl" 8 2,
      make_arm_node 3 "Arm 3: Nushell Static Check (onix-menu.nu)" 12 3,
      make_arm_node 4 "Arm 4: Nushell Static Check (onix-keys.nu)" 16 4,
      make_arm_node 5 "Arm 5: Nushell Static Check (onix-theme.nu)" 20 5,
      make_arm_node 6 "Arm 6: Project Colocated Desktop Checks DAG" 24 6,
      make_merge_all_node 7 "Final Verdict: Merge(All) Onix Desktop Verification" 28 merge_inputs,
    ],
    edges = [
      { source = 1, target = 28 },
      { source = 5, target = 29 },
      { source = 9, target = 30 },
      { source = 13, target = 31 },
      { source = 17, target = 32 },
      { source = 21, target = 33 },
      { source = 25, target = 34 },
    ],
    configs = [
      make_exec 0 eval_desktop_cmd 60,
      make_exec 1 eval_cockpit_cmd 60,
      make_exec 2 eval_tokens_cmd 60,
      make_exec 3 nu_check_menu_cmd 60,
      make_exec 4 nu_check_keys_cmd 60,
      make_exec 5 nu_check_theme_cmd 60,
      make_exec 6 project_checks_cmd 60,
      make_merge_all 7 merge_inputs,
    ],
    triggers = [],
  }
) | Workflow
