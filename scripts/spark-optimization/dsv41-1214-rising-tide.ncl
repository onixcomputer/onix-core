# Typed Lattice orchestration DAG for multi-lab DeepSeek-V4.1-Flash-1214
# rising-tide optimization & verification on the 3x DGX Spark TP3 cluster.
#
# Nodes (strict correctness-before-timing DAG, Passes 1..9):
#   1. compiler-lab-qualify       -> EngramFast v3 (+ engram_pack.c 4KB roundtrip) + EXL3 Wave4 + EXL3 MoE SM121a guard (Wave 9c) + EXL3 MoE w13 NW=2 hybrid dispatch (Wave 11) + FlashInfer guard + MXFP8 small-M + MXFP8 wo_a BMM SM121a + DSpark Markov INT8 + DSpark draft lm_head INT8/FP8 (+ chunked KV guard) + GB10 mHC dispatch guard + DSpark MXFP4 MoE SM121a (Wave 10) + streaming mHC prenorm SM121a v3b
#   2. spark-live-probe           -> read-only live health, NVMe feature-8, 4K QD1, & c=1 decode probe on 3x Sparks (or reuse wave_arms.json when cluster is running another workload)
#   3. inference-lab-nvme         -> PhysicalHardware NVMe feature-8 ingestion & storage-vs-decode separation receipt
#   4. inference-lab-hillclimb    -> PhysicalHardware ceiling-first Control-Candidate-Control ledger receipt (Waves 1..5b)
#   5. inference-lab-roce         -> PhysicalHardware 3-Spark 200G RoCEv2 NCCL collective sweep & Pareto selector receipt
#   6. inference-lab-engram-io    -> PhysicalHardware disjoint-range NVMe EngramFast v3 (io_uring + O_DIRECT + packed 4KB) receipt
#   7. inference-lab-exl3-moe     -> PhysicalHardware EXL3 MoE SM121a compact-grid SM saturation, SPEC_K concurrency Pareto & 4.18x KV guard receipt (Pass 7)
#   8. inference-lab-wave10       -> PhysicalHardware Wave 10 SM121a stack (engram.wkv RowTP, DSpark MXFP4 MoE, NCCL CH4 RoCEv2 & honest mHC audit) receipt (Pass 8)
#   9. inference-lab-wave11       -> PhysicalHardware Wave 11 SM121a hybrid EXL3 w13 NW=2 occupancy & direct mHC crossover receipt (Pass 9)
#  10. multilab-summary           -> emit consolidated SHA-256 evidence summary across all 19 lab receipts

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
    description = "Multi-lab DeepSeek-V4.1-Flash-1214 qualification, live Spark probe, FlashInfer/mHC/DSpark/MXFP8/EXL3-MoE-SM121a/Wave10/Wave11 guards, and inference-lab PhysicalHardware receipts (Passes 1..9)",
    created = "2026-12-15T06:00:00Z",
    modified = "2026-12-21T03:20:00Z",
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
      label = "inference-lab-engram-io",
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
    {
      id = 7,
      label = "inference-lab-exl3-moe",
      x = 168,
      y = 0,
      input_ports = [
        { id = 70, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 71, label = "stdout", type_tag = "string" },
        { id = 72, label = "stderr", type_tag = "string" },
        { id = 73, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 8,
      label = "inference-lab-wave10",
      x = 196,
      y = 0,
      input_ports = [
        { id = 80, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 81, label = "stdout", type_tag = "string" },
        { id = 82, label = "stderr", type_tag = "string" },
        { id = 83, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 9,
      label = "inference-lab-wave11",
      x = 224,
      y = 0,
      input_ports = [
        { id = 90, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 91, label = "stdout", type_tag = "string" },
        { id = 92, label = "stderr", type_tag = "string" },
        { id = 93, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 10,
      label = "inference-lab-mac-pro",
      x = 252,
      y = 0,
      input_ports = [
        { id = 100, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 101, label = "stdout", type_tag = "string" },
        { id = 102, label = "stderr", type_tag = "string" },
        { id = 103, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 11,
      label = "onix-darwin-apple-compute",
      x = 280,
      y = 0,
      input_ports = [
        { id = 110, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 111, label = "stdout", type_tag = "string" },
        { id = 112, label = "stderr", type_tag = "string" },
        { id = 113, label = "exit",   type_tag = "exitcode" },
      ],
    },
    {
      id = 12,
      label = "multilab-summary",
      x = 308,
      y = 0,
      input_ports = [
        { id = 120, label = "stdin", type_tag = "string" },
      ],
      output_ports = [
        { id = 121, label = "stdout", type_tag = "string" },
        { id = 122, label = "stderr", type_tag = "string" },
        { id = 123, label = "exit",   type_tag = "exitcode" },
      ],
    },
  ],
  edges = [
    { source = 11, target = 20 },
    { source = 21, target = 30 },
    { source = 31, target = 40 },
    { source = 41, target = 50 },
    { source = 51, target = 60 },
    { source = 61, target = 70 },
    { source = 71, target = 80 },
    { source = 81, target = 90 },
    { source = 91, target = 100 },
    { source = 101, target = 110 },
    { source = 111, target = 120 },
  ],
  configs = [
    shell_config 1 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; CLAB=${CLAB_DIR:-/home/brittonr/git/OnixResearch/compiler-lab}; rm -rf \"$RUN_DIR/compiler_qualify\" \"$RUN_DIR/flashinfer_guard\" \"$RUN_DIR/exl3_qualify\" \"$RUN_DIR/exl3_moe_sm121_qualify\" \"$RUN_DIR/exl3_moe_w13_qualify\" \"$RUN_DIR/mxfp8_small_m_qualify\" \"$RUN_DIR/mxfp8_woa_bmm_qualify\" \"$RUN_DIR/dspark_markov_qualify\" \"$RUN_DIR/dspark_lm_head_qualify\" \"$RUN_DIR/mhc_dispatch_qualify\" \"$RUN_DIR/dspark_fp4_moe_qualify\" \"$RUN_DIR/mhc_prenorm_qualify\" \"$RUN_DIR/mac_pro_m2_ultra_qualify\" && python3 \"$CLAB/extensions/engram_fast/qualify.py\" --out \"$RUN_DIR/compiler_qualify\" && python3 \"$CLAB/extensions/exl3_swiglu_clamp/qualify.py\" --out \"$RUN_DIR/exl3_qualify\" && python3 \"$CLAB/extensions/exl3_moe_sm121_guard/qualify.py\" --out \"$RUN_DIR/exl3_moe_sm121_qualify\" && python3 \"$CLAB/extensions/exl3_moe_w13_sm121/qualify.py\" --out \"$RUN_DIR/exl3_moe_w13_qualify\" && python3 \"$CLAB/extensions/mxfp8_small_m/qualify.py\" --out \"$RUN_DIR/mxfp8_small_m_qualify\" && python3 \"$CLAB/extensions/mxfp8_woa_bmm_sm121/qualify.py\" --out \"$RUN_DIR/mxfp8_woa_bmm_qualify\" && python3 \"$CLAB/extensions/dspark_markov_int8/qualify.py\" --out \"$RUN_DIR/dspark_markov_qualify\" && python3 \"$CLAB/extensions/dspark_lm_head_int8/qualify.py\" --out \"$RUN_DIR/dspark_lm_head_qualify\" && python3 \"$CLAB/extensions/mhc_dispatch_guard/qualify.py\" --out \"$RUN_DIR/mhc_dispatch_qualify\" && python3 \"$CLAB/extensions/dspark_mxfp4_moe_sm121/qualify.py\" --out \"$RUN_DIR/dspark_fp4_moe_qualify\" && python3 \"$CLAB/extensions/mhc_prenorm_sm121/qualify.py\" --out \"$RUN_DIR/mhc_prenorm_qualify\" && python3 \"$CLAB/extensions/mlx_m2_ultra_superopt/qualify.py\" --out \"$RUN_DIR/mac_pro_m2_ultra_qualify\" && if [ -f \"$RUN_DIR/flashinfer_autotune_configs.json\" ]; then python3 \"$CLAB/extensions/flashinfer_autotune_guard/qualify.py\" --cache \"$RUN_DIR/flashinfer_autotune_configs.json\" --out \"$RUN_DIR/flashinfer_guard\"; else python3 \"$CLAB/extensions/flashinfer_autotune_guard/qualify.py\" --out \"$RUN_DIR/flashinfer_guard\"; fi" 120,
    shell_config 2 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; mkdir -p \"$RUN_DIR\"; if [ -f \"$RUN_DIR/wave_arms.json\" ]; then echo \"using existing $RUN_DIR/wave_arms.json\"; elif [ -z \"${FORCE_LIVE_PROBE:-}\" ] && [ -f \"$RUN_DIR/live_probe.json\" ]; then echo \"using existing $RUN_DIR/live_probe.json\"; else python3 /home/brittonr/git/onix-core/scripts/spark-optimization/spark_probe.py --mode arm --arm-id lattice_live_check --samples 2 --max-tokens 128 --out \"$RUN_DIR/live_probe.json\"; fi" 300,
    shell_config 3 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/nvme_receipt\" && if [ -f \"$RUN_DIR/nvme_input.json\" ]; then cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- nvme-coalescing --input \"$RUN_DIR/nvme_input.json\" --out \"$RUN_DIR/nvme_receipt\"; else cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- nvme-coalescing --out \"$RUN_DIR/nvme_receipt\"; fi" 120,
    shell_config 4 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/hillclimb_receipt\" && if [ -f \"$RUN_DIR/hillclimb_input.json\" ]; then cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- serving-hill-climb --input \"$RUN_DIR/hillclimb_input.json\" --out \"$RUN_DIR/hillclimb_receipt\"; else cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- serving-hill-climb --out \"$RUN_DIR/hillclimb_receipt\"; fi" 120,
    shell_config 5 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/roce_receipt\" && if [ -f \"$RUN_DIR/roce_input.json\" ]; then cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- spark-rdma-tp --input \"$RUN_DIR/roce_input.json\" --out \"$RUN_DIR/roce_receipt\"; else cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- spark-rdma-tp --out \"$RUN_DIR/roce_receipt\"; fi" 120,
    shell_config 6 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/engram_io_receipt\" && if [ -f \"$RUN_DIR/engram_io_input.json\" ]; then cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- engram-nvme-io --input \"$RUN_DIR/engram_io_input.json\" --out \"$RUN_DIR/engram_io_receipt\"; else cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- engram-nvme-io --out \"$RUN_DIR/engram_io_receipt\"; fi" 120,
    shell_config 7 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/exl3_moe_spec_receipt\" && cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- exl3-moe-spec-guard --out \"$RUN_DIR/exl3_moe_spec_receipt\"" 120,
    shell_config 8 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/wave10_stack_receipt\" && cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- wave10-sm121-stack --out \"$RUN_DIR/wave10_stack_receipt\"" 120,
    shell_config 9 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/wave11_w13_receipt\" && cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- wave11-exl3-w13-guard --out \"$RUN_DIR/wave11_w13_receipt\"" 120,
    shell_config 10 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ILAB=${ILAB_DIR:-/home/brittonr/git/OnixResearch/inference-lab}; rm -rf \"$RUN_DIR/mac_pro_m2_ultra_receipt\" && cargo run --manifest-path \"$ILAB/Cargo.toml\" --locked --quiet -- mac-pro-m2-ultra-superopt --out \"$RUN_DIR/mac_pro_m2_ultra_receipt\"" 120,
    shell_config 11 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; ODARWIN=${ODARWIN_DIR:-/home/brittonr/git/OnixResearch/onix-darwin}; mkdir -p \"$RUN_DIR/onix_darwin_apple_compute\" && cargo run --manifest-path \"$ODARWIN/Cargo.toml\" -p onix-darwin-ctl --bin onix-darwin-ctl --locked --quiet -- apple-compute audit-m2-ultra > \"$RUN_DIR/onix_darwin_apple_compute/audit.json\"" 120,
    shell_config 12 "RUN_DIR=${DSV41_RUN_DIR:-/tmp/dsv41-rising-tide-latest}; sha256sum \"$RUN_DIR/compiler_qualify/summary.json\" \"$RUN_DIR/flashinfer_guard/summary.json\" \"$RUN_DIR/exl3_qualify/summary.json\" \"$RUN_DIR/exl3_moe_sm121_qualify/summary.json\" \"$RUN_DIR/exl3_moe_w13_qualify/summary.json\" \"$RUN_DIR/mxfp8_small_m_qualify/summary.json\" \"$RUN_DIR/mxfp8_woa_bmm_qualify/summary.json\" \"$RUN_DIR/dspark_markov_qualify/summary.json\" \"$RUN_DIR/dspark_lm_head_qualify/summary.json\" \"$RUN_DIR/mhc_dispatch_qualify/summary.json\" \"$RUN_DIR/dspark_fp4_moe_qualify/summary.json\" \"$RUN_DIR/mhc_prenorm_qualify/summary.json\" \"$RUN_DIR/mac_pro_m2_ultra_qualify/summary.json\" \"$RUN_DIR/nvme_receipt/results.json\" \"$RUN_DIR/hillclimb_receipt/results.json\" \"$RUN_DIR/roce_receipt/results.json\" \"$RUN_DIR/engram_io_receipt/results.json\" \"$RUN_DIR/exl3_moe_spec_receipt/results.json\" \"$RUN_DIR/wave10_stack_receipt/results.json\" \"$RUN_DIR/wave11_w13_receipt/results.json\" \"$RUN_DIR/mac_pro_m2_ultra_receipt/results.json\" \"$RUN_DIR/onix_darwin_apple_compute/audit.json\"" 60,
  ],
}
) | Workflow
