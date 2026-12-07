# Sketch to Cairn workflow (aspen3 tablet mode).
# Pipeline: sketch-capture -> sketch-compile -> emit Decision Card.
#
# Each stage prints one line of JSON that the next stage reads on stdin:
#   1. sketch-capture               capture manifest (sketch.png, voice intent, Mneme pin)
#   2. sketch-compile compile       Cairn change scaffold + starter Lattice DAG + change.diff
#   3. sketch-compile card          Decision Card in ~/.local/state/onix-deck/cards
#
# Validate:  lattice import --check /etc/onix/workflows/multimodal/sketch-to-cairn.ncl
# Import:    lattice import /etc/onix/workflows/multimodal/sketch-to-cairn.ncl
# Run:       lattice run --allow-local-effects sketch-to-cairn \
#              --env ONIX_SKETCH_SOURCE=region --env ONIX_SKETCH_VOICE=1 \
#              --env ONIX_SKETCH_PROJECT=onixcomputer/onix-core
#
# Inputs come from the environment (`lattice run --env KEY=VAL`):
#   ONIX_SKETCH_SESSION_ID     optional validated single-component session ID
#   ONIX_SKETCH_SOURCE         region | latest-rnote | clipboard | file:PATH (latest-rnote)
#   ONIX_SKETCH_VOICE          1 to record a spoken intent with pw-record + earwig
#   ONIX_SKETCH_NOTE           typed intent
#   ONIX_SKETCH_PROJECT        target repository, org/repo (onixcomputer/onix-core)
#   ONIX_SKETCH_DRY_RUN        1 to compile with the offline template, no vision model
#   ONIX_VISION_URL            OpenAI-compatible chat completions endpoint (loopback by default)
#   ONIX_VISION_ALLOW_REMOTE   1 to permit external (non-loopback) vision origins

let Port = { id | Number, label | String, type_tag | String } in
let Node = { id | Number, label | String, x | Number, y | Number, input_ports | Array Port, output_ports | Array Port } in
let Edge = { source | Number, target | Number } in
let EnvVar = { key | String, value | String } in
let SecretEnvVar = { name | String, provider | String, key | String, field | Array String } in
let NodeConfig = { node_id | Number, kind | String, command | String, cwd | Array String, env | Array EnvVar, secret_env | Array SecretEnvVar, http_method | String, url | String, headers | Array EnvVar, body | Array String, file_operation | String, file_path | String, file_content | Array String, overwrite | Bool, allowed_roots | Array String, timeout_secs | Number, pipe_stdin | Bool } in
let Meta = { name | String, description | String, created | String, modified | String } in
let Workflow = { meta | Meta, nodes | Array Node, edges | Array Edge, configs | Array NodeConfig } in
let shell_node = fun node_id node_label node_x =>
  let base = node_id * 10 in
  {
    id = node_id,
    label = node_label,
    x = node_x,
    y = 0,
    input_ports = [
      { id = base, label = "stdin", type_tag = "string" },
    ],
    output_ports = [
      { id = base + 1, label = "stdout", type_tag = "string" },
      { id = base + 2, label = "stderr", type_tag = "string" },
      { id = base + 3, label = "exit", type_tag = "exitcode" },
    ],
  }
in
let shell_config = fun config_node_id config_command config_timeout config_pipe => {
  node_id = config_node_id,
  kind = "shell",
  command = config_command,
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
  timeout_secs = config_timeout,
  pipe_stdin = config_pipe,
} in
(
{
  meta = {
    name = "sketch-to-cairn",
    description = "Capture a pen sketch and spoken intent on aspen3, compile it into a staged Cairn change with a vision model, and emit an onix-deck Decision Card",
    created = "2026-12-07T00:00:00Z",
    modified = "2026-12-07T00:00:00Z",
  },
  nodes = [
    shell_node 1 "sketch-capture" 0,
    shell_node 2 "sketch-compile" 28,
    shell_node 3 "emit-decision-card" 56,
  ],
  edges = [
    { source = 11, target = 20 },
    { source = 21, target = 30 },
  ],
  configs = [
    # Region selection plus up to ONIX_SKETCH_VOICE_SECONDS of speech.
    shell_config 1 "sketch-capture" 240 false,
    # A local vision model answers in well under the 300 s bound.
    shell_config 2 "sketch-compile compile --capture -" 300 true,
    shell_config 3 "sketch-compile card --result -" 30 true,
  ],
}
) | Workflow
