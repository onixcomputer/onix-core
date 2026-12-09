# Typed Lattice 6-node continuous self-improving Kiln+Lattice factory loop DAG:
#   Node 0: Select Next Ready Cairn Task / kiln.failure-trace.v1 / Vein Seam Hotspots
#   Node 1: Dispatch Kiln Agent Swarm inside disposable worktree
#   Node 2: Collect Merge (trusted_context + swarm_out, pure)
#   Node 3: Run Trusted Verification Gates (onixos-gen-verify + chaoscontrol-fleet-gate + benchmarks/fleet-vs-k8s/run.nu)
#   Node 4: Promote Strict Gate-Passing Candidate or Revert & Record decisions.tsv
#   Node 5: Condition Gate (`HILLCLIMB_VERDICT=PROMOTED` vs `REVERTED`, pure)
#
# Validate with:
#   nickel typecheck workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl
#   lattice import --check workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl
#   lattice import workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl
#   lattice authority inspect k8s-100x-hillclimb
let Port = { id | Number, label | String, type_tag | String } in
let Node = { id | Number, label | String, x | Number, y | Number, input_ports | Array Port, output_ports | Array Port } in
let Edge = { source | Number, target | Number } in
let EnvVar = { key | String, value | String } in
let SecretEnvVar = { name | String, provider | String, key | String, field | Array String, value | optional | Dyn } in
let ConditionBranch = { label | String, predicate | String } in
let SubworkflowInputMapping = { parent_input | String, child_input | String } in
let SubworkflowOutputMapping = { child_output | String, parent_output | String } in
let ApprovalAuthority = { profile | String, local_actors | Array String, accepted_abilities | Array String, prohibit_self_approval | Bool, delegated_policy_reference | Dyn } in
let ApprovalExpiry = { decision_ttl_millis | Number, resume_ttl_millis | Number, approval_must_be_fresh_at_resume | Bool, clock_source | String } in
let ApprovalReason = { required | Bool, identity_bound | Bool, max_bytes | Number } in
let ApprovalResumeValue = { name | String, type_tag | String } in
let ApprovalResume = { values | Array ApprovalResumeValue, credential_bindings | Array String } in
let ApprovalTerminal = { on_rejection | String, on_expiry | String } in
let ApprovalNodeConfig = { gate_id | String, safe_summary | String, selected_input_ports | Array String, required_artifacts | Array String, authority | ApprovalAuthority, expiry | ApprovalExpiry, reason | ApprovalReason, resume | ApprovalResume, terminal | ApprovalTerminal, required_non_claims | Array String } in
let NodeConfig = { node_id | Number, kind | String, runtime_kind | String, runtime_key | String, effect_policy | String, cache_policy | String, retry_policy | String, artifact_policy | String, command | String, cwd | Array String, env | Array EnvVar, secret_env | Array SecretEnvVar, http_method | String, url | String, headers | Array EnvVar, body | Array String, file_operation | String, file_path | String, file_content | Array String, overwrite | Bool, allowed_roots | Array String, image_path | String, image_allowed_roots | Array String, image_max_bytes | Number, agent_target | String, agent_prompt | String, agent_prompt_file | Array String, agent_output_mode | String, agent_model_hint | Array String, agent_tool_policy | String, agent_context_refs | Array String, agent_cwd | Array String, agent_session | Array String, condition_branches | Array ConditionBranch | default = [], merge_policy | String | default = "", merge_required_inputs | Array String | default = [], subworkflow_name | String | default = "", subworkflow_input_mappings | Array SubworkflowInputMapping | default = [], subworkflow_output_mappings | Array SubworkflowOutputMapping | default = [], approval | Array ApprovalNodeConfig | default = [], timeout_secs | Number, pipe_stdin | Bool } in
let TriggerInputBinding = { input_label | String, source_kind | String, source_name | String, type_tag | String, required | Bool } in
let Trigger = { id | String, workflow_name | String, enabled | Bool, kind | String, webhook_method | String, webhook_path | String, webhook_content_types | Array String, auth_kind | String, auth_provider | String, auth_key | String, auth_field | Array String, auth_header | String, schedule_interval_secs | Number, schedule_next_run_epoch_ms | Number, schedule_missed_run_policy | String, input_bindings | Array TriggerInputBinding, overlap_policy | String, idempotency_policy | String, idempotency_json_pointer | String } in
let Meta = { name | String, description | String, created | String, modified | String } in
let Workflow = { meta | Meta, nodes | Array Node, edges | Array Edge, configs | Array NodeConfig, triggers | Array Trigger } in
let make_shell = fun id cmd timeout pipe => {
  node_id = id, kind = "shell", runtime_kind = "shell", runtime_key = "default",
  effect_policy = "process", cache_policy = "", retry_policy = "", artifact_policy = "",
  command = cmd, cwd = [], env = [], secret_env = [],
  http_method = "", url = "", headers = [], body = [],
  file_operation = "", file_path = "", file_content = [], overwrite = false, allowed_roots = [],
  image_path = "", image_allowed_roots = [], image_max_bytes = 0,
  agent_target = "", agent_prompt = "", agent_prompt_file = [], agent_output_mode = "",
  agent_model_hint = [], agent_tool_policy = "", agent_context_refs = [], agent_cwd = [], agent_session = [],
  condition_branches = [], merge_policy = "", merge_required_inputs = [],
  subworkflow_name = "", subworkflow_input_mappings = [], subworkflow_output_mappings = [], approval = [],
  timeout_secs = timeout, pipe_stdin = pipe,
} in
let make_merge = fun id req_inputs => {
  node_id = id, kind = "merge", runtime_kind = "merge", runtime_key = "default",
  effect_policy = "pure", cache_policy = "", retry_policy = "", artifact_policy = "",
  command = "", cwd = [], env = [], secret_env = [],
  http_method = "", url = "", headers = [], body = [],
  file_operation = "", file_path = "", file_content = [], overwrite = false, allowed_roots = [],
  image_path = "", image_allowed_roots = [], image_max_bytes = 0,
  agent_target = "", agent_prompt = "", agent_prompt_file = [], agent_output_mode = "",
  agent_model_hint = [], agent_tool_policy = "", agent_context_refs = [], agent_cwd = [], agent_session = [],
  condition_branches = [], merge_policy = "collect", merge_required_inputs = req_inputs,
  subworkflow_name = "", subworkflow_input_mappings = [], subworkflow_output_mappings = [], approval = [],
  timeout_secs = 0, pipe_stdin = false,
} in
let make_condition = fun id => {
  node_id = id, kind = "condition", runtime_kind = "condition", runtime_key = "default",
  effect_policy = "pure", cache_policy = "", retry_policy = "", artifact_policy = "",
  command = "", cwd = [], env = [], secret_env = [],
  http_method = "", url = "", headers = [], body = [],
  file_operation = "", file_path = "", file_content = [], overwrite = false, allowed_roots = [],
  image_path = "", image_allowed_roots = [], image_max_bytes = 0,
  agent_target = "", agent_prompt = "", agent_prompt_file = [], agent_output_mode = "",
  agent_model_hint = [], agent_tool_policy = "", agent_context_refs = [], agent_cwd = [], agent_session = [],
  condition_branches = [
    { label = "promoted", predicate = "contains:HILLCLIMB_VERDICT=PROMOTED" },
    { label = "reverted", predicate = "contains:HILLCLIMB_VERDICT=REVERTED" },
  ],
  merge_policy = "", merge_required_inputs = [],
  subworkflow_name = "", subworkflow_input_mappings = [], subworkflow_output_mappings = [], approval = [],
  timeout_secs = 0, pipe_stdin = false,
} in
let select_work_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/hillclimb-select-work.nu\"" in
let dispatch_swarm_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/hillclimb-dispatch-swarm.nu\"" in
let verify_gates_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/hillclimb-verify-gates.nu\"" in
let promote_or_revert_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/hillclimb-promote-or-revert.nu\"" in
(
  {
    meta = {
      name = "k8s-100x-hillclimb",
      description = "Continuous self-improving Kiln+Lattice factory loop: reads next ready Cairn task, kiln.failure-trace.v1, or vein seam hotspots, dispatches Kiln agent swarm inside a disposable worktree, runs onixos-gen-verify + chaoscontrol-fleet-gate + benchmarks/fleet-vs-k8s/run.nu, and promotes only strictly gate-passing candidates.",
      created = "2026-12-09T20:15:00+00:00",
      modified = "2026-12-09T20:15:00+00:00",
    },
    nodes = [
      { id = 0, label = "Select Next Ready Cairn Task / Failure Trace / Vein Hotspot", x = 0, y = 0, input_ports = [{ id = 0, label = "stdin", type_tag = "string" }], output_ports = [{ id = 1, label = "stdout", type_tag = "string" }, { id = 2, label = "stderr", type_tag = "string" }, { id = 3, label = "exit", type_tag = "exitcode" }] },
      { id = 1, label = "Dispatch Kiln Agent Swarm", x = 360, y = -120, input_ports = [{ id = 4, label = "stdin", type_tag = "string" }], output_ports = [{ id = 5, label = "stdout", type_tag = "string" }, { id = 6, label = "stderr", type_tag = "string" }, { id = 7, label = "exit", type_tag = "exitcode" }] },
      { id = 2, label = "Merge Trusted Context & Swarm Output", x = 720, y = 0, input_ports = [{ id = 8, label = "trusted_context", type_tag = "any" }, { id = 9, label = "swarm_out", type_tag = "any" }], output_ports = [{ id = 10, label = "merged", type_tag = "any" }] },
      { id = 3, label = "Run Verification Gates (Gen-Verify + ChaosControl + Bench)", x = 1080, y = 0, input_ports = [{ id = 11, label = "stdin", type_tag = "string" }], output_ports = [{ id = 12, label = "stdout", type_tag = "string" }, { id = 13, label = "stderr", type_tag = "string" }, { id = 14, label = "exit", type_tag = "exitcode" }] },
      { id = 4, label = "Promote Strict Gate-Passing Candidate or Revert", x = 1440, y = 0, input_ports = [{ id = 15, label = "stdin", type_tag = "string" }], output_ports = [{ id = 16, label = "stdout", type_tag = "string" }, { id = 17, label = "stderr", type_tag = "string" }, { id = 18, label = "exit", type_tag = "exitcode" }] },
      { id = 5, label = "Gate Hillclimb Verdict (PROMOTED vs REVERTED)", x = 1800, y = 0, input_ports = [{ id = 19, label = "value", type_tag = "any" }], output_ports = [{ id = 20, label = "promoted", type_tag = "any" }, { id = 21, label = "reverted", type_tag = "any" }] },
    ],
    edges = [
      { source = 1, target = 4 },
      { source = 1, target = 8 },
      { source = 5, target = 9 },
      { source = 10, target = 11 },
      { source = 12, target = 15 },
      { source = 16, target = 19 },
    ],
    configs = [
      make_shell 0 select_work_cmd 120 true,
      make_shell 1 dispatch_swarm_cmd 1800 true,
      make_merge 2 ["trusted_context", "swarm_out"],
      make_shell 3 verify_gates_cmd 3600 true,
      make_shell 4 promote_or_revert_cmd 120 true,
      make_condition 5,
    ],
    triggers = [],
  }
) | Workflow
