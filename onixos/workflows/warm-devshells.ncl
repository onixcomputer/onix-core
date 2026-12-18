# Typed 14-node Lattice Nickel DAG for Zero-Nix Mantle DevShell Fleet Pre-Warming.
#
# Pre-warms devShell locks, fast-path direnv caches, and store closures across
# key OnixResearch repositories in parallel using native Lattice DAG nodes
# (zero Nix daemon required).
#
# Import & run with:
#   lattice import onixos/workflows/warm-devshells.ncl
#   lattice run warm-devshells --allow-local-effects \
#     --root warm_devshells=/tmp/onixos-warm-devshells
#
# Optional runtime overrides:
#   MANTLE_REPOS_ROOT=/home/brittonr/git
#   MANTLE_WARM_OUT=/tmp/onixos-warm-devshells
#   MANTLE_BIN=/home/brittonr/.local/bin/mantle
#   ONIX_BIN=/home/brittonr/.local/bin/onix
#
# DAG topology:
#   Node 0  : discover-repos — probe target repos & devShell inputs under repos_root
#   Node 1  : gate-discovered-repos — Condition (REPOS_DISCOVERED=true vs false)
#   Nodes 2..8 (7 parallel per-repo arms — lock/cache warm + direnv export + closure extract):
#     2: lattice       (OnixResearch/lattice)
#     3: mneme         (OnixResearch/mneme)
#     4: compiler-lab  (OnixResearch/compiler-lab)
#     5: systems-lab   (OnixResearch/systems-lab)
#     6: data-lab      (OnixResearch/data-lab)
#     7: rwkv-clm      (rwkv-clm)
#     8: mantle        (OnixResearch/mantle)
#   Node 9  : collect-warm-arms — Merge(collect) all 7 parallel repo arms
#   Node 10 : verify-closures — verify referenced store paths exist on disk
#   Node 11 : gate-closures-verified — Condition (CLOSURES_VERIFIED=PASS vs FAIL)
#   Node 12 : report-readiness — aggregate fleet readiness receipt & emit READY.ok
#   Node 13 : verify-ready-sentinel — File capability gate reading READY.ok from root `warm_devshells`
let repos_root = "/home/brittonr/git" in
let out_root = "/tmp/onixos-warm-devshells" in

let target_repos = [
  { key = "lattice", rel = "OnixResearch/lattice" },
  { key = "mneme", rel = "OnixResearch/mneme" },
  { key = "compiler-lab", rel = "OnixResearch/compiler-lab" },
  { key = "systems-lab", rel = "OnixResearch/systems-lab" },
  { key = "data-lab", rel = "OnixResearch/data-lab" },
  { key = "rwkv-clm", rel = "rwkv-clm" },
  { key = "mantle", rel = "OnixResearch/mantle" },
]
in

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

let make_file_gate = fun id rel_path =>
  base_node_config
  & {
    node_id = id,
    kind = "file",
    runtime_kind = "",
    runtime_key = "",
    file_operation = "read",
    file_path = rel_path,
    allowed_roots = ["warm_devshells"],
    timeout_secs = 30,
  }
in

let env_setup =
  "let root = ($env.MANTLE_REPOS_ROOT? | default \"%{repos_root}\"); let out = ($env.MANTLE_WARM_OUT? | default \"%{out_root}\"); mkdir $out"
in

let repo_table_nu =
  "["
  ++ (
    target_repos
    |> std.array.map (fun r => "{key: \"%{r.key}\", rel: \"%{r.rel}\"}")
    |> std.string.join ", "
  )
  ++ "]"
in

let discover_cmd =
  "nu --no-config-file -c '%{env_setup}; let repos = (%{repo_table_nu} | each {|r| let p = ($root | path join $r.rel); let exists = ($p | path exists); { key: $r.key, path: $p, exists: $exists, has_flake_lock: (($p | path join \"flake.lock\") | path exists), has_devenv_nix: (($p | path join \"devenv.nix\") | path exists), has_devenv_profile: (($p | path join \".devenv/profile\") | path exists), has_crunch_ncl: (($p | path join \"crunch.ncl\") | path exists), has_mantle_lock: (($p | path join \".mantle/devshell-lock\") | path exists) } }); let found = ($repos | where exists | length); { schema: \"onixos.warm-devshells-discover.v1\", repos_root: $root, discovered_count: $found, repos: $repos } | to json --indent 2 | save -f ($out | path join \"discovered.json\"); let ok = (if $found > 0 { \"true\" } else { \"false\" }); print $\"REPOS_DISCOVERED=($ok)\\ndiscovered=($found)/7\"'"
in

let warm_repo_cmd = fun repo =>
  "nu --no-config-file -c '%{env_setup}; let key = \"%{repo.key}\"; let repo_path = ($root | path join \"%{repo.rel}\"); let receipt_path = ($out | path join $\"warm-($key).json\"); if not ($repo_path | path exists) { { schema: \"onixos.warm-devshells-arm.v1\", repo: $key, path: $repo_path, status: \"absent\", print_env_ok: false, direnv_warm_ok: false, store_paths: [] } | to json --indent 2 | save -f $receipt_path; print $\"ARM=($key) status=absent\"; exit 0 }; let home = ($env.HOME? | default \"/home/brittonr\"); let mantle_bin = (if ($env.MANTLE_BIN? | default \"\" | is-not-empty) { $env.MANTLE_BIN } else if (($home | path join \".local/bin/mantle\") | path exists) { $home | path join \".local/bin/mantle\" } else { \"mantle\" }); let onix_bin = (if ($env.ONIX_BIN? | default \"\" | is-not-empty) { $env.ONIX_BIN } else if (($home | path join \".local/bin/onix\") | path exists) { $home | path join \".local/bin/onix\" } else { \"onix\" }); let compat = (if (\"/nix/store\" | path exists) { [\"--nix-compat\"] } else { [] }); let onix_res = (do { cd $repo_path; ^$onix_bin develop --auto --print-env json } | complete); let env_res = (if $onix_res.exit_code == 0 { $onix_res } else { do { cd $repo_path; ^$mantle_bin ...$compat shell --auto --print-env json } | complete }); let print_env_ok = ($env_res.exit_code == 0 and ($env_res.stdout | str trim | is-not-empty)); if $print_env_ok { $env_res.stdout | save -f ($out | path join $\"env-($key).json\") }; let direnv_res = (do { cd $repo_path; ^$mantle_bin ...$compat direnv export --format sh } | complete); let direnv_warm_ok = ($direnv_res.exit_code == 0); let raw_text = (if $print_env_ok { $env_res.stdout } else { \"\" }); let store_paths = ($raw_text | parse --regex \"(?P<p>/(?:nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+)\" | get p | uniq | sort); let status = (if $print_env_ok { \"warmed\" } else { \"unwarmed\" }); { schema: \"onixos.warm-devshells-arm.v1\", repo: $key, path: $repo_path, status: $status, print_env_ok: $print_env_ok, direnv_warm_ok: $direnv_warm_ok, store_path_count: ($store_paths | length), store_paths: $store_paths, stderr_tail: ($env_res.stderr | str trim | str substring 0..400) } | to json --indent 2 | save -f $receipt_path; print $\"ARM=($key) status=($status) store_paths=($store_paths | length) direnv_warm=($direnv_warm_ok)\"'"
in

let verify_closures_cmd =
  "nu --no-config-file -c '%{env_setup}; let keys = [\"lattice\", \"mneme\", \"compiler-lab\", \"systems-lab\", \"data-lab\", \"rwkv-clm\", \"mantle\"]; let checks = ($keys | each {|k| let rf = ($out | path join $\"warm-($k).json\"); if not ($rf | path exists) { error make { msg: $\"missing warm receipt ($rf)\" } }; let r = (open $rf); let missing = ($r.store_paths | where {|sp| not ($sp | path exists) }); { repo: $k, status: $r.status, store_path_count: ($r.store_paths | length), verified_count: (($r.store_paths | length) - ($missing | length)), missing_count: ($missing | length), missing_paths: $missing } }); let total_missing = ($checks | get missing_count | math sum); let total_verified = ($checks | get verified_count | math sum); let verdict = (if $total_missing == 0 { \"PASS\" } else { \"FAIL\" }); { schema: \"onixos.warm-devshells-closures.v1\", verdict: $verdict, total_verified: $total_verified, total_missing: $total_missing, repos: $checks } | to json --indent 2 | save -f ($out | path join \"closures.json\"); print $\"CLOSURES_VERIFIED=($verdict)\\nverified=($total_verified)\\nmissing=($total_missing)\"'"
in

let report_readiness_cmd =
  "nu --no-config-file -c '%{env_setup}; let disc = (open ($out | path join \"discovered.json\")); let clos = (open ($out | path join \"closures.json\")); let warmed = ($clos.repos | where status == \"warmed\" | length); let absent = ($clos.repos | where status == \"absent\" | length); let unwarmed = ($clos.repos | where status == \"unwarmed\" | length); let summary = { schema: \"onixos.warm-devshells-readiness.v1\", repos_root: $disc.repos_root, discovered_count: $disc.discovered_count, warmed_count: $warmed, unwarmed_count: $unwarmed, absent_count: $absent, verified_store_paths: $clos.total_verified, missing_store_paths: $clos.total_missing, closures_verdict: $clos.verdict, repos: $clos.repos }; $summary | to json --indent 2 | save -f ($out | path join \"readiness.json\"); let sentinel = $\"WARM_DEVSHELLS_READY=true\\nwarmed=($warmed)\\nunwarmed=($unwarmed)\\nabsent=($absent)\\nverified_store_paths=($clos.total_verified)\\n\"; $sentinel | save -f ($out | path join \"READY.ok\"); print -n $sentinel'"
in

{
  meta = {
    name = "warm-devshells",
    description = "Typed 14-node zero-Nix Lattice DAG discovering OnixResearch fleet repos (lattice, mneme, compiler-lab, systems-lab, data-lab, rwkv-clm, mantle), warming devShell locks and direnv caches in parallel via onix develop / mantle direnv export, verifying materialized store closures, and emitting a fleet readiness receipt.",
    created = "2026-12-18T05:10:00+00:00",
    modified = "2026-12-18T05:10:00+00:00",
  },
  nodes = [
    { id = 0, label = "discover-repos", x = 0, y = 0, input_ports = [{ id = 0, label = "stdin", type_tag = "string" }], output_ports = [{ id = 1, label = "stdout", type_tag = "string" }, { id = 2, label = "stderr", type_tag = "string" }, { id = 3, label = "exit", type_tag = "exitcode" }] },
    { id = 1, label = "gate-discovered-repos", x = 260, y = 0, input_ports = [{ id = 4, label = "value", type_tag = "any" }], output_ports = [{ id = 5, label = "pass", type_tag = "any" }, { id = 6, label = "fail", type_tag = "any" }] },
    { id = 2, label = "warm-repo-lattice", x = 560, y = -360, input_ports = [{ id = 7, label = "stdin", type_tag = "string" }], output_ports = [{ id = 8, label = "stdout", type_tag = "string" }, { id = 9, label = "stderr", type_tag = "string" }, { id = 10, label = "exit", type_tag = "exitcode" }] },
    { id = 3, label = "warm-repo-mneme", x = 560, y = -240, input_ports = [{ id = 11, label = "stdin", type_tag = "string" }], output_ports = [{ id = 12, label = "stdout", type_tag = "string" }, { id = 13, label = "stderr", type_tag = "string" }, { id = 14, label = "exit", type_tag = "exitcode" }] },
    { id = 4, label = "warm-repo-compiler-lab", x = 560, y = -120, input_ports = [{ id = 15, label = "stdin", type_tag = "string" }], output_ports = [{ id = 16, label = "stdout", type_tag = "string" }, { id = 17, label = "stderr", type_tag = "string" }, { id = 18, label = "exit", type_tag = "exitcode" }] },
    { id = 5, label = "warm-repo-systems-lab", x = 560, y = 0, input_ports = [{ id = 19, label = "stdin", type_tag = "string" }], output_ports = [{ id = 20, label = "stdout", type_tag = "string" }, { id = 21, label = "stderr", type_tag = "string" }, { id = 22, label = "exit", type_tag = "exitcode" }] },
    { id = 6, label = "warm-repo-data-lab", x = 560, y = 120, input_ports = [{ id = 23, label = "stdin", type_tag = "string" }], output_ports = [{ id = 24, label = "stdout", type_tag = "string" }, { id = 25, label = "stderr", type_tag = "string" }, { id = 26, label = "exit", type_tag = "exitcode" }] },
    { id = 7, label = "warm-repo-rwkv-clm", x = 560, y = 240, input_ports = [{ id = 27, label = "stdin", type_tag = "string" }], output_ports = [{ id = 28, label = "stdout", type_tag = "string" }, { id = 29, label = "stderr", type_tag = "string" }, { id = 30, label = "exit", type_tag = "exitcode" }] },
    { id = 8, label = "warm-repo-mantle", x = 560, y = 360, input_ports = [{ id = 31, label = "stdin", type_tag = "string" }], output_ports = [{ id = 32, label = "stdout", type_tag = "string" }, { id = 33, label = "stderr", type_tag = "string" }, { id = 34, label = "exit", type_tag = "exitcode" }] },
    {
      id = 9,
      label = "collect-warm-arms",
      x = 880,
      y = 0,
      input_ports = [
        { id = 35, label = "lattice", type_tag = "any" },
        { id = 36, label = "mneme", type_tag = "any" },
        { id = 37, label = "compiler-lab", type_tag = "any" },
        { id = 38, label = "systems-lab", type_tag = "any" },
        { id = 39, label = "data-lab", type_tag = "any" },
        { id = 40, label = "rwkv-clm", type_tag = "any" },
        { id = 41, label = "mantle", type_tag = "any" },
      ],
      output_ports = [{ id = 42, label = "merged", type_tag = "any" }],
    },
    { id = 10, label = "verify-closures", x = 1160, y = 0, input_ports = [{ id = 43, label = "stdin", type_tag = "string" }], output_ports = [{ id = 44, label = "stdout", type_tag = "string" }, { id = 45, label = "stderr", type_tag = "string" }, { id = 46, label = "exit", type_tag = "exitcode" }] },
    { id = 11, label = "gate-closures-verified", x = 1420, y = 0, input_ports = [{ id = 47, label = "value", type_tag = "any" }], output_ports = [{ id = 48, label = "pass", type_tag = "any" }, { id = 49, label = "fail", type_tag = "any" }] },
    { id = 12, label = "report-readiness", x = 1680, y = 0, input_ports = [{ id = 50, label = "stdin", type_tag = "string" }], output_ports = [{ id = 51, label = "stdout", type_tag = "string" }, { id = 52, label = "stderr", type_tag = "string" }, { id = 53, label = "exit", type_tag = "exitcode" }] },
    { id = 13, label = "verify-ready-sentinel", x = 1940, y = 0, input_ports = [{ id = 54, label = "trigger", type_tag = "any" }], output_ports = [{ id = 55, label = "content", type_tag = "string" }, { id = 56, label = "metadata", type_tag = "json" }, { id = 57, label = "bytes_written", type_tag = "string" }] },
  ],
  edges = [
    { source = 1, target = 4 },
    { source = 5, target = 7 },
    { source = 5, target = 11 },
    { source = 5, target = 15 },
    { source = 5, target = 19 },
    { source = 5, target = 23 },
    { source = 5, target = 27 },
    { source = 5, target = 31 },
    { source = 8, target = 35 },
    { source = 12, target = 36 },
    { source = 16, target = 37 },
    { source = 20, target = 38 },
    { source = 24, target = 39 },
    { source = 28, target = 40 },
    { source = 32, target = 41 },
    { source = 42, target = 43 },
    { source = 44, target = 47 },
    { source = 48, target = 50 },
    { source = 51, target = 54 },
  ],
  configs = [
    make_shell 0 repos_root discover_cmd 60,
    make_condition 1 "REPOS_DISCOVERED" "true" "false",
    make_shell 2 repos_root (warm_repo_cmd (std.array.at 0 target_repos)) 300,
    make_shell 3 repos_root (warm_repo_cmd (std.array.at 1 target_repos)) 300,
    make_shell 4 repos_root (warm_repo_cmd (std.array.at 2 target_repos)) 300,
    make_shell 5 repos_root (warm_repo_cmd (std.array.at 3 target_repos)) 300,
    make_shell 6 repos_root (warm_repo_cmd (std.array.at 4 target_repos)) 300,
    make_shell 7 repos_root (warm_repo_cmd (std.array.at 5 target_repos)) 300,
    make_shell 8 repos_root (warm_repo_cmd (std.array.at 6 target_repos)) 300,
    make_merge 9 ["lattice", "mneme", "compiler-lab", "systems-lab", "data-lab", "rwkv-clm", "mantle"],
    make_shell 10 repos_root verify_closures_cmd 120,
    make_condition 11 "CLOSURES_VERIFIED" "PASS" "FAIL",
    make_shell 12 repos_root report_readiness_cmd 60,
    make_file_gate 13 "READY.ok",
  ],
  triggers = [
    {
      id = "daily-warm-devshells",
      workflow_name = "warm-devshells",
      enabled = false,
      kind = "schedule",
      webhook_method = "",
      webhook_path = "",
      webhook_content_types = [],
      auth_kind = "none",
      auth_provider = "",
      auth_key = "",
      auth_field = [],
      auth_header = "",
      schedule_interval_secs = 86400,
      schedule_next_run_epoch_ms = 0,
      schedule_missed_run_policy = "skip",
      input_bindings = [],
      overlap_policy = "forbid",
      idempotency_policy = "none",
      idempotency_json_pointer = "",
    },
  ],
}
