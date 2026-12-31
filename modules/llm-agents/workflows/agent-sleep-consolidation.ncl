# Overnight Agent Sleep-Consolidation & Guard-Compiler Lattice DAG
#
# Chains:
#   1. sync-scopes           -> reconcile authorized Mneme repo scopes (0600)
#   2. backfill-transcripts  -> read-only incremental curator over omp + agy SQLite DBs
#   3. deterministic-curate  -> deterministic `mneme memory consolidate` (zero blind acceptance)
#   4. compile-guards        -> promote eligible playbooks into `mneme-compiled-guards.v1`
#   5. voi-experiment-plan   -> rank Epistemic Debt & crucial experiments by VOI
#   6. rsi-oracle-export     -> opt-in `mneme.oracle-verdict-export.v1` for rsi-lab sleep LoRA
#
# Validate: lattice lint --strict modules/llm-agents/workflows/agent-sleep-consolidation.ncl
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
}
in
let NodeConfig = {
  node_id | Number,
  kind | String,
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
  timeout_secs | Number,
  pipe_stdin | Bool,
}
in
let Meta = {
  name | String,
  description | String,
  created | String,
  modified | String,
}
in
let Workflow = {
  meta | Meta,
  nodes | Array Node,
  edges | Array Edge,
  configs | Array NodeConfig,
}
in

let sleep_env = [
  { key = "ONIX_HOOK_BIN", value = "onix-agent-hook" },
  { key = "MNEME_BIN", value = "mneme" },
  { key = "MNEME_VAULT", value = "" },
  { key = "SLEEP_SCOPE", value = "project:onixresearch" },
  { key = "BACKFILL_LIMIT", value = "100" },
  { key = "RSI_SLEEP_EXPORT", value = "0" },
  { key = "RSI_EXPORT_DIR", value = "" },
]
in

let shell_node = fun n name =>
  {
    id = n,
    label = name,
    x = (n - 1) * 260,
    y = 0,
    input_ports = [{ id = 10 * n, label = "stdin", type_tag = "string" }],
    output_ports = [
      { id = 10 * n + 1, label = "stdout", type_tag = "string" },
      { id = 10 * n + 2, label = "stderr", type_tag = "string" },
      { id = 10 * n + 3, label = "exit", type_tag = "exitcode" },
    ],
  }
in

let chain = fun from to => { source = 10 * from + 1, target = 10 * to } in

let shell_cfg = fun n timeout script =>
  {
    node_id = n,
    kind = "shell",
    command = script,
    cwd = [],
    env = sleep_env,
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
    timeout_secs = timeout,
    pipe_stdin = n > 1,
  }
in

let n_sync = 1 in
let n_backfill = 2 in
let n_curate = 3 in
let n_guards = 4 in
let n_voi = 5 in
let n_rsi = 6 in

({
  meta = {
    name = "agent-sleep-consolidation",
    description = "Overnight closed-loop Mneme + OnixStack consolidation: scope sync, read-only omp/agy transcript backfill, deterministic consolidation, playbook-to-guard compilation, VOI experiment ranking, and opt-in rsi-lab oracle verdict export.",
    created = "2026-12-30T00:00:00Z",
    modified = "2026-12-30T00:00:00Z",
  },
  nodes = [
    shell_node n_sync "sync-scopes",
    shell_node n_backfill "backfill-transcripts",
    shell_node n_curate "deterministic-curate",
    shell_node n_guards "compile-guards",
    shell_node n_voi "voi-experiment-plan",
    shell_node n_rsi "rsi-oracle-export",
  ],
  edges = [
    chain n_sync n_backfill,
    chain n_backfill n_curate,
    chain n_curate n_guards,
    chain n_guards n_voi,
    chain n_voi n_rsi,
  ],
  configs = [
    shell_cfg n_sync 30 "\"$ONIX_HOOK_BIN\" sync-scopes",
    shell_cfg n_backfill 120 "\"$ONIX_HOOK_BIN\" backfill-transcripts --limit \"$BACKFILL_LIMIT\"",
    shell_cfg n_curate 180 "vault=\"${MNEME_VAULT:-$HOME/.local/share/mneme/britton-desktop}\"; \"$MNEME_BIN\" memory consolidate \"$vault\" --scope \"$SLEEP_SCOPE\" || true",
    shell_cfg n_guards 60 "\"$ONIX_HOOK_BIN\" compile-guards",
    shell_cfg n_voi 60 "vault=\"${MNEME_VAULT:-$HOME/.local/share/mneme/britton-desktop}\"; \"$MNEME_BIN\" memory plan-experiments \"$vault\" --scope \"$SLEEP_SCOPE\" || true",
    shell_cfg n_rsi 120 "if [ \"${RSI_SLEEP_EXPORT:-0}\" = \"1\" ]; then vault=\"${MNEME_VAULT:-$HOME/.local/share/mneme/britton-desktop}\"; out=\"${RSI_EXPORT_DIR:-$HOME/.cache/onix-stack}/rsi-oracle-verdicts.jsonl\"; \"$MNEME_BIN\" memory export-oracle-verdicts \"$vault\" --scope \"$SLEEP_SCOPE\" > \"$out\"; echo \"exported:$out\"; else echo \"rsi-export:skipped\"; fi",
  ],
}
) | Workflow
