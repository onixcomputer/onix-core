# Typed Lattice orchestration DAG for multi-lab DeepSeek-V4.1-Flash-1214
# rising-tide optimization & verification on the 3x DGX Spark TP3 cluster.
#
# Nodes (strict correctness-before-timing DAG):
#   1. compiler-lab-qualify    -> Engram 65,536-pair LUT oracle + EXL3 Wave4 patch gate + FlashInfer MXFP8 autotune bucket coverage guard
#   2. spark-live-probe        -> read-only live health, NVMe feature-8, 4K QD1, & c=1 decode probe on 3x Sparks
#   3. inference-lab-nvme      -> PhysicalHardware NVMe feature-8 ingestion & storage-vs-decode separation receipt
#   4. inference-lab-hillclimb -> PhysicalHardware ceiling-first Control-Candidate-Control ledger receipt (Waves 1..4)
#   5. inference-lab-roce      -> PhysicalHardware 3-Spark 200G RoCEv2 NCCL collective sweep & Pareto selector receipt
#   6. multilab-summary        -> emit consolidated SHA-256 evidence summary across all lab receipts

let Port = { id | Number, label | String, type_tag | String } in
let Node = { id | Number, label | String, x | Number, y | Number, input_ports | Array Port, output_ports | Array Port } in
let Edge = { source | Number, target | Number } in
let EnvVar = { key | String, value | String } in
let SecretEnvVar = { name | String, provider | String, key | String, field | Array String } in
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
} in
let Meta = { name | String, description | String, created | String, modified | String } in
let Workflow = { meta | Meta, nodes | Array Node, edges | Array Edge, configs | Array NodeConfig } in
let shell_defaults = {
  kind = "shell",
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
  pipe_stdin = false,
} in
let shell_config = fun id cmd timeout =>
  shell_defaults & { node_id = id, command = cmd, timeout_secs = timeout } in
(
{
  meta = {
    name = "dsv41-1214-rising-tide",
    description = "Multi-lab DeepSeek-V4.1-Flash-1214 qualification, live Spark probe, FlashInfer guard, and inference-lab PhysicalHardware receipts (Pass 1 + Pass 2)",
    created = "2026-12-15T06:00:00Z",
    modified = "2026-12-15T09:05:00Z",
  },
  nodes = [
    {
      id = 1,
      label = "compiler-lab-qualify",
      x = 0,
      y = 0,
      input_ports = [
        { id = 10, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 11, label = "stdout", type_tag = "string" },
        { id = 12, label = "stderr", type_tag = "string" },
        { id = 13, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 2,
      label = "spark-live-probe",
      x = 28,
      y = 0,
      input_ports = [
        { id = 20, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 21, label = "stdout", type_tag = "string" },
        { id = 22, label = "stderr", type_tag = "string" },
        { id = 23, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 3,
      label = "inference-lab-nvme",
      x = 56,
      y = 0,
      input_ports = [
        { id = 30, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 31, label = "stdout", type_tag = "string" },
        { id = 32, label = "stderr", type_tag = "string" },
        { id = 33, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 4,
      label = "inference-lab-hillclimb",
      x = 84,
      y = 0,
      input_ports = [
        { id = 40, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 41, label = "stdout", type_tag = "string" },
        { id = 42, label = "stderr", type_tag = "string" },
        { id = 43, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 5,
      label = "inference-lab-roce",
      x = 112,
      y = 0,
      input_ports = [
        { id = 50, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 51, label = "stdout", type_tag = "string" },
        { id = 52, label = "stderr", type_tag = "string" },
        { id = 53, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 6,
      label = "multilab-summary",
      x = 140,
      y = 0,
      input_ports = [
        { id = 60, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 61, label = "stdout", type_tag = "string" },
        { id = 62, label = "stderr", type_tag = "string" },
        { id = 63, label = "exit",   type_tag = "exitcode" },
      ],
    },
  ],
  edges = [
    { source = 11, target = 20 },
    { source = 21, target = 30 },
    { source = 31, target = 40 },
    { source = 41, target = 50 },
    { source = 51, target = 60 },
  ],
  configs = [
    shell_config 1 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; rm -rf \"$RUN_DIR/compiler_qualify\" \"$RUN_DIR/flashinfer_guard\" \"$RUN_DIR/exl3_qualify\" \"$RUN_DIR/mxfp8_small_m_qualify\" && python3 /home/brittonr/git/OnixResearch/compiler-lab/extensions/engram_fast/qualify.py --out \"$RUN_DIR/compiler_qualify\" && python3 /home/brittonr/git/OnixResearch/compiler-lab/extensions/exl3_swiglu_clamp/qualify.py --out \"$RUN_DIR/exl3_qualify\" && python3 /home/brittonr/git/OnixResearch/compiler-lab/extensions/mxfp8_small_m/qualify.py --out \"$RUN_DIR/mxfp8_small_m_qualify\" && if [ -f \"$RUN_DIR/flashinfer_autotune_configs.json\" ]; then python3 /home/brittonr/git/OnixResearch/compiler-lab/extensions/flashinfer_autotune_guard/qualify.py --cache \"$RUN_DIR/flashinfer_autotune_configs.json\" --out \"$RUN_DIR/flashinfer_guard\"; else python3 /home/brittonr/git/OnixResearch/compiler-lab/extensions/flashinfer_autotune_guard/qualify.py --out \"$RUN_DIR/flashinfer_guard\"; fi" 120,
    shell_config 2 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; mkdir -p \"$RUN_DIR\"; if [ -f \"$RUN_DIR/wave_arms.json\" ]; then echo \"using existing $RUN_DIR/wave_arms.json\"; else python3 /home/brittonr/git/onix-core/scripts/spark-optimization/spark_probe.py --mode arm --arm-id lattice_live_check --samples 2 --max-tokens 128 --out \"$RUN_DIR/live_probe.json\"; fi" 300,
    shell_config 3 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; rm -rf \"$RUN_DIR/nvme_receipt\" && if [ -f \"$RUN_DIR/nvme_input.json\" ]; then cargo run --manifest-path /home/brittonr/git/OnixResearch/inference-lab/Cargo.toml --locked --quiet -- nvme-coalescing --input \"$RUN_DIR/nvme_input.json\" --out \"$RUN_DIR/nvme_receipt\"; else cargo run --manifest-path /home/brittonr/git/OnixResearch/inference-lab/Cargo.toml --locked --quiet -- nvme-coalescing --out \"$RUN_DIR/nvme_receipt\"; fi" 120,
    shell_config 4 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; rm -rf \"$RUN_DIR/hillclimb_receipt\" && if [ -f \"$RUN_DIR/hillclimb_input.json\" ]; then cargo run --manifest-path /home/brittonr/git/OnixResearch/inference-lab/Cargo.toml --locked --quiet -- serving-hill-climb --input \"$RUN_DIR/hillclimb_input.json\" --out \"$RUN_DIR/hillclimb_receipt\"; else cargo run --manifest-path /home/brittonr/git/OnixResearch/inference-lab/Cargo.toml --locked --quiet -- serving-hill-climb --out \"$RUN_DIR/hillclimb_receipt\"; fi" 120,
    shell_config 5 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; rm -rf \"$RUN_DIR/roce_receipt\" && if [ -f \"$RUN_DIR/roce_input.json\" ]; then cargo run --manifest-path /home/brittonr/git/OnixResearch/inference-lab/Cargo.toml --locked --quiet -- spark-rdma-tp --input \"$RUN_DIR/roce_input.json\" --out \"$RUN_DIR/roce_receipt\"; else cargo run --manifest-path /home/brittonr/git/OnixResearch/inference-lab/Cargo.toml --locked --quiet -- spark-rdma-tp --out \"$RUN_DIR/roce_receipt\"; fi" 120,
    shell_config 6 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; sha256sum \"$RUN_DIR/compiler_qualify/summary.json\" \"$RUN_DIR/flashinfer_guard/summary.json\" \"$RUN_DIR/exl3_qualify/summary.json\" \"$RUN_DIR/mxfp8_small_m_qualify/summary.json\" \"$RUN_DIR/nvme_receipt/results.json\" \"$RUN_DIR/hillclimb_receipt/results.json\" \"$RUN_DIR/roce_receipt/results.json\"" 60,
  ],
}
) | Workflow
