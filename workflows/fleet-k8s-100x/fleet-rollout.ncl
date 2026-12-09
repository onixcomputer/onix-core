# Typed Lattice 8-node fail-closed fleet rollout & auto-rollback DAG:
#   Node 0: Verify Signed PASS Receipts (onixos-gen-verify + chaoscontrol-fleet-gate)
#   Node 1: Replicate Closure via Mantle CAS over Iroh
#   Node 2: Drain Target Host via Kiln DisruptionBudget
#   Node 3: Deploy via `onix deploy` (`remote_ack`)
#   Node 4: Live Smoke Checks (kiln_machines, Mantle CAS, Molten Raft, Iroh peer RTT)
#   Node 5: Condition Gate (`ROLLOUT_SMOKE_VERDICT=PASS` vs `FAIL`, pure)
#   Node 6: On PASS -> Commit Generation & Write Cairn Evidence Receipt
#   Node 7: On FAIL -> Auto-Rollback to Previous Generation & Emit kiln.failure-trace.v1
#
# Validate with:
#   nickel typecheck workflows/fleet-k8s-100x/fleet-rollout.ncl
#   lattice import --check workflows/fleet-k8s-100x/fleet-rollout.ncl
#   lattice import workflows/fleet-k8s-100x/fleet-rollout.ncl
#   lattice authority inspect fleet-rollout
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
    { label = "pass", predicate = "contains:ROLLOUT_SMOKE_VERDICT=PASS" },
    { label = "fail", predicate = "contains:ROLLOUT_SMOKE_VERDICT=FAIL" },
  ],
  merge_policy = "", merge_required_inputs = [],
  subworkflow_name = "", subworkflow_input_mappings = [], subworkflow_output_mappings = [], approval = [],
  timeout_secs = 0, pipe_stdin = false,
} in
let verify_receipts_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/rollout-verify-receipts.nu\"" in
let replicate_cas_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/rollout-replicate-cas.nu\"" in
let drain_host_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/rollout-drain-host.nu\"" in
let deploy_host_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/rollout-deploy-host.nu\"" in
let smoke_verify_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/rollout-smoke-verify.nu\"" in
let commit_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/rollout-rollback-or-commit.nu\" --mode commit" in
let rollback_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/rollout-rollback-or-commit.nu\" --mode rollback" in
(
  {
    meta = {
      name = "fleet-rollout",
      description = "Typed Lattice 8-node fail-closed fleet rollout DAG: requires signed PASS receipts from onixos-gen-verify and chaoscontrol-fleet-gate, replicates closure via Mantle CAS over Iroh, drains target host via Kiln DisruptionBudget, deploys via onix deploy (remote_ack), runs live smoke checks (kiln_machines, Mantle CAS, Molten Raft, Iroh peer RTT), auto-rolls back on failure, and writes a Cairn evidence receipt.",
      created = "2026-12-09T20:15:00+00:00",
      modified = "2026-12-09T20:15:00+00:00",
    },
    nodes = [
      { id = 0, label = "Verify Signed PASS Receipts (Fail-Closed Gate)", x = 0, y = 0, input_ports = [{ id = 0, label = "stdin", type_tag = "string" }], output_ports = [{ id = 1, label = "stdout", type_tag = "string" }, { id = 2, label = "stderr", type_tag = "string" }, { id = 3, label = "exit", type_tag = "exitcode" }] },
      { id = 1, label = "Replicate Closure via Mantle CAS over Iroh", x = 320, y = 0, input_ports = [{ id = 4, label = "stdin", type_tag = "string" }], output_ports = [{ id = 5, label = "stdout", type_tag = "string" }, { id = 6, label = "stderr", type_tag = "string" }, { id = 7, label = "exit", type_tag = "exitcode" }] },
      { id = 2, label = "Drain Target Host via Kiln DisruptionBudget", x = 640, y = 0, input_ports = [{ id = 8, label = "stdin", type_tag = "string" }], output_ports = [{ id = 9, label = "stdout", type_tag = "string" }, { id = 10, label = "stderr", type_tag = "string" }, { id = 11, label = "exit", type_tag = "exitcode" }] },
      { id = 3, label = "Deploy via onix deploy (remote_ack)", x = 960, y = 0, input_ports = [{ id = 12, label = "stdin", type_tag = "string" }], output_ports = [{ id = 13, label = "stdout", type_tag = "string" }, { id = 14, label = "stderr", type_tag = "string" }, { id = 15, label = "exit", type_tag = "exitcode" }] },
      { id = 4, label = "Live Smoke Checks (Kiln, Mantle CAS, Molten Raft, Iroh RTT)", x = 1280, y = 0, input_ports = [{ id = 16, label = "stdin", type_tag = "string" }], output_ports = [{ id = 17, label = "stdout", type_tag = "string" }, { id = 18, label = "stderr", type_tag = "string" }, { id = 19, label = "exit", type_tag = "exitcode" }] },
      { id = 5, label = "Gate Live Smoke Verdict (PASS vs FAIL)", x = 1600, y = 0, input_ports = [{ id = 20, label = "value", type_tag = "any" }], output_ports = [{ id = 21, label = "pass", type_tag = "any" }, { id = 22, label = "fail", type_tag = "any" }] },
      { id = 6, label = "Commit Generation & Write Cairn Evidence Receipt", x = 1920, y = -120, input_ports = [{ id = 23, label = "stdin", type_tag = "string" }], output_ports = [{ id = 24, label = "stdout", type_tag = "string" }, { id = 25, label = "stderr", type_tag = "string" }, { id = 26, label = "exit", type_tag = "exitcode" }] },
      { id = 7, label = "Auto-Rollback & Emit kiln.failure-trace.v1", x = 1920, y = 120, input_ports = [{ id = 27, label = "stdin", type_tag = "string" }], output_ports = [{ id = 28, label = "stdout", type_tag = "string" }, { id = 29, label = "stderr", type_tag = "string" }, { id = 30, label = "exit", type_tag = "exitcode" }] },
    ],
    edges = [
      { source = 1, target = 4 },
      { source = 5, target = 8 },
      { source = 9, target = 12 },
      { source = 13, target = 16 },
      { source = 17, target = 20 },
      { source = 21, target = 23 },
      { source = 22, target = 27 },
    ],
    configs = [
      make_shell 0 verify_receipts_cmd 60 true,
      make_shell 1 replicate_cas_cmd 900 true,
      make_shell 2 drain_host_cmd 300 true,
      make_shell 3 deploy_host_cmd 900 true,
      make_shell 4 smoke_verify_cmd 180 true,
      make_condition 5,
      make_shell 6 commit_cmd 120 true,
      make_shell 7 rollback_cmd 300 true,
    ],
    triggers = [],
  }
) | Workflow
