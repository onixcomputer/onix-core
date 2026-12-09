# Typed Lattice 6-node parallel fail-closed verification DAG for OnixOS generations:
#   Node 0: Preflight & Candidate Binding (zero-Python/zero-POSIX ratchet)
#   Parallel Arms (fan-out from Node 0):
#     Node 1 (Arm 0): Evaluate OnixOS Nickel service contracts (`onix check` / `nickel typecheck`)
#     Node 2 (Arm 1a): Build Mantle-backed OnixOS generation (`onix build <host> --inventory onixos/host/inventory.ncl --json`)
#     Node 3 (Arm 1b): Audit required units (`iroh-ssh`, `kiln-fleet`, `mantle-cas`, `molten`, `onixos-boot-commit`), ESP budget <= 150 MiB, zero .sh/.py
#   Node 4: Collect Merge (pure)
#   Node 5: Fail-Closed Manifest Emitter (BLAKE3-pinned `onixos-gen-manifest.json`, `ONIXOS_GEN_VERIFY_VERDICT=PASS|FAIL`)
#
# Validate with:
#   nickel typecheck workflows/fleet-k8s-100x/onixos-gen-verify.ncl
#   lattice import --check workflows/fleet-k8s-100x/onixos-gen-verify.ncl
#   lattice import workflows/fleet-k8s-100x/onixos-gen-verify.ncl
#   lattice authority inspect onixos-gen-verify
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
let preflight_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/gen-preflight.nu\"" in
let eval_contracts_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/gen-eval-contracts.nu\"" in
let build_closure_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/gen-build-closure.nu\"" in
let audit_closure_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/gen-audit-closure.nu\"" in
let emit_manifest_cmd = "nu --stdin \"workflows/fleet-k8s-100x/scripts/gen-emit-manifest.nu\"" in
(
  {
    meta = {
      name = "onixos-gen-verify",
      description = "Typed Lattice 6-node fail-closed OnixOS generation verification DAG: evaluates OnixOS Nickel service contracts, builds the Mantle-backed OnixOS generation, audits required units (iroh-ssh, kiln-fleet, mantle-cas, molten, onixos-boot-commit), ESP budget <= 150 MiB, and zero .sh/.py scripts, and emits a BLAKE3-pinned onixos-gen-manifest.json.",
      created = "2026-12-09T20:15:00+00:00",
      modified = "2026-12-09T20:15:00+00:00",
    },
    nodes = [
      { id = 0, label = "Preflight & Candidate Commit Binding", x = 0, y = 0, input_ports = [{ id = 0, label = "stdin", type_tag = "string" }], output_ports = [{ id = 1, label = "stdout", type_tag = "string" }, { id = 2, label = "stderr", type_tag = "string" }, { id = 3, label = "exit", type_tag = "exitcode" }] },
      { id = 1, label = "Arm 0: Evaluate OnixOS Nickel Contracts", x = 360, y = -120, input_ports = [{ id = 4, label = "stdin", type_tag = "string" }], output_ports = [{ id = 5, label = "stdout", type_tag = "string" }, { id = 6, label = "stderr", type_tag = "string" }, { id = 7, label = "exit", type_tag = "exitcode" }] },
      { id = 2, label = "Arm 1a: Build Mantle-Backed OnixOS Generation", x = 360, y = 120, input_ports = [{ id = 8, label = "stdin", type_tag = "string" }], output_ports = [{ id = 9, label = "stdout", type_tag = "string" }, { id = 10, label = "stderr", type_tag = "string" }, { id = 11, label = "exit", type_tag = "exitcode" }] },
      { id = 3, label = "Arm 1b: Audit Units, ESP <= 150 MiB & Zero-POSIX", x = 720, y = 120, input_ports = [{ id = 12, label = "stdin", type_tag = "string" }], output_ports = [{ id = 13, label = "stdout", type_tag = "string" }, { id = 14, label = "stderr", type_tag = "string" }, { id = 15, label = "exit", type_tag = "exitcode" }] },
      { id = 4, label = "Collect Verification Arms", x = 1080, y = 0, input_ports = [{ id = 16, label = "arm_contracts", type_tag = "any" }, { id = 17, label = "arm_closure_audit", type_tag = "any" }], output_ports = [{ id = 18, label = "merged", type_tag = "any" }] },
      { id = 5, label = "Emit BLAKE3-Pinned onixos-gen-manifest.json", x = 1440, y = 0, input_ports = [{ id = 19, label = "stdin", type_tag = "string" }], output_ports = [{ id = 20, label = "stdout", type_tag = "string" }, { id = 21, label = "stderr", type_tag = "string" }, { id = 22, label = "exit", type_tag = "exitcode" }] },
    ],
    edges = [
      { source = 1, target = 4 },
      { source = 1, target = 8 },
      { source = 9, target = 12 },
      { source = 5, target = 16 },
      { source = 13, target = 17 },
      { source = 18, target = 19 },
    ],
    configs = [
      make_shell 0 preflight_cmd 120 true,
      make_shell 1 eval_contracts_cmd 300 true,
      make_shell 2 build_closure_cmd 1800 true,
      make_shell 3 audit_closure_cmd 300 true,
      make_merge 4 ["arm_contracts", "arm_closure_audit"],
      make_shell 5 emit_manifest_cmd 120 true,
    ],
    triggers = [],
  }
) | Workflow
