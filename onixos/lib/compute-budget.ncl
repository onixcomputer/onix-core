# Unified host compute-scheduling budget contracts and pure helpers for OnixOS.
#
# Unifies fragmented host compute/scheduling planes (`mantle`'s
# `GlobalBuildScheduler` / shared POSIX FIFO jobserver / `chunk_affinity`,
# `p2p-builder-pool`, `aspen-compute-agent`, and Slurm reservations) under a
# single compile-time typed Nickel compute-budget contract so all planes share
# one host-wide jobserver and CPU/memory envelope without silent oversubscription.

let _default_jobserver_dir : String = "/run/mantle-scheduler" in
let _default_jobserver_fifo : String = "/run/mantle-scheduler/jobserver.fifo" in
let _default_jobserver_owner : String = "root" in
let _default_jobserver_group : String = "wheel" in
let _max_host_vcpus : Number = 1024 in

let _is_int = fun v =>
  std.is_number v && std.number.is_integer v
in

let _is_positive_int = fun v =>
  _is_int v && v >= 1
in

let _is_non_neg_int = fun v =>
  _is_int v && v >= 0
in

let _is_valid_host_vcpus = fun v =>
  _is_positive_int v && v <= _max_host_vcpus
in

let _is_valid_unix_name = fun v =>
  std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
in

let _is_valid_jobserver_fifo = fun v =>
  std.is_string v
  && std.string.is_match "^/run/[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$" v
  && !(std.string.contains ".." v)
  && !(std.string.is_match "(^|/)\\.(/|$)" v)
  && !(std.string.is_match "^/run/secrets(/|$)" v)
in

let _validate_jobserver_fifo = fun v =>
  if _is_valid_jobserver_fifo v then
    'Ok
  else
    'Error {
      message = "JobserverFifoPath violation: '%{std.to_string v}' must be a clean absolute path under /run/<dir>/<name> without '..', whitespace, shell quotes, or /run/secrets",
    }
in

let _JobserverFifoPath = std.contract.from_validator _validate_jobserver_fifo in

let _PositiveInt =
  std.contract.custom (fun label value =>
    if _is_positive_int value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "expected a positive integer (>= 1), got '%{std.to_string value}'"
      |> std.contract.blame
  )
in

let _NonNegInt =
  std.contract.custom (fun label value =>
    if _is_non_neg_int value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "expected a non-negative integer (>= 0), got '%{std.to_string value}'"
      |> std.contract.blame
  )
in

let _HostVcpus =
  std.contract.custom (fun label value =>
    if _is_valid_host_vcpus value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "expected host_vcpus in 1..=%{std.to_string _max_host_vcpus}, got '%{std.to_string value}'"
      |> std.contract.blame
  )
in

let _UnixName =
  std.contract.custom (fun label value =>
    if _is_valid_unix_name value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "expected a valid Unix group/user name, got '%{std.to_string value}'"
      |> std.contract.blame
  )
in

let _parent_dir : String -> String = fun path =>
  let parts = std.string.split "/" path in
  let len = std.array.length parts in
  if len <= 2 then
    "/"
  else
    std.array.slice 0 (len - 1) parts |> std.string.join "/"
in

let _jobserver_runtime_dir = fun fifo_path =>
  let checked = fifo_path | _JobserverFifoPath in
  _parent_dir checked
in

# Prefixes the jobserver runtime directory with '-' for systemd ReadWritePaths
# so service activation never crashes with 226/NAMESPACE if systemd-tmpfiles
# has not yet created /run/mantle-scheduler.
let _jobserver_read_write_path = fun fifo_path =>
  "-%{_jobserver_runtime_dir fifo_path}"
in

let _require_unix_name = fun label name =>
  if _is_valid_unix_name name then
    name
  else
    std.fail_with "compute-budget: invalid tmpfiles %{label} '%{std.to_string name}'"
in

let _jobserver_dir_tmpfiles_line = fun op fifo_path group =>
  let dir = _jobserver_runtime_dir fifo_path in
  let grp = _require_unix_name "group" group in
  "%{op} %{dir} 2775 %{_default_jobserver_owner} %{grp} -"
in

# Single canonical systemd-tmpfiles `d` rule for the shared jobserver runtime
# directory (OnixOS native host format: 5 fields).
# Uses setgid 2775 so FIFOs created by `mantle-daemon` (Group=brittonr)
# inherit group `wheel` (0660 brittonr:wheel) for cross-service rw access.
let _jobserver_tmpfiles_rule_with_group = _jobserver_dir_tmpfiles_line "d" in

let _jobserver_tmpfiles_rule = fun fifo_path =>
  _jobserver_tmpfiles_rule_with_group fifo_path _default_jobserver_group
in

let _jobserver_tmpfiles_entry = _jobserver_tmpfiles_rule in

# Companion `z` systemd-tmpfiles rule enforcing setgid `2775 root:<group>` on
# an already-existing jobserver runtime directory across live switches.
let _jobserver_tmpfiles_z_rule_with_group = _jobserver_dir_tmpfiles_line "z" in

let _jobserver_tmpfiles_z_rule = fun fifo_path =>
  _jobserver_tmpfiles_z_rule_with_group fifo_path _default_jobserver_group
in

# Paired `d` + `z` systemd-tmpfiles rules so both cold boots (`d`) and live
# switches over pre-existing directories (`z`) converge to `2775 root:<group>`.
let _jobserver_tmpfiles_entries_with_group = fun fifo_path group =>
  [
    _jobserver_tmpfiles_rule_with_group fifo_path group,
    _jobserver_tmpfiles_z_rule_with_group fifo_path group,
  ]
in

let _jobserver_tmpfiles_entries = fun fifo_path =>
  _jobserver_tmpfiles_entries_with_group fifo_path _default_jobserver_group
in

# Companion `z` rule converging a pre-existing jobserver FIFO from an earlier
# generation (e.g. `0660 <owner>:<owner>`) to `0660 <owner>:<group>` on live switch.
let _jobserver_fifo_tmpfiles_z_rule = fun fifo_path owner group =>
  let checked_fifo = fifo_path | _JobserverFifoPath in
  let usr = _require_unix_name "owner" owner in
  let grp = _require_unix_name "group" group in
  "z %{checked_fifo} 0660 %{usr} %{grp} -"
in

# Complete `d` + `z` directory and `z` FIFO tmpfiles entries emitted by `mantle-daemon`.
let _jobserver_daemon_tmpfiles_entries = fun fifo_path owner group =>
  (_jobserver_tmpfiles_entries_with_group fifo_path group)
  @ [_jobserver_fifo_tmpfiles_z_rule fifo_path owner group]
in

# Privileged (`+`) systemd `ExecStartPre` command invoking `systemd-tmpfiles --create`
# scoped to the jobserver runtime directory so live service restarts apply `d` + `z`
# without requiring a cold reboot.
let _jobserver_tmpfiles_exec_start_pre = fun fifo_path =>
  let dir = _jobserver_runtime_dir fifo_path in
  "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=%{dir}"
in

let _jobserver_nixos_tmpfiles_rule = fun fifo_path group =>
  "%{_jobserver_tmpfiles_rule_with_group fifo_path group} -"
in

let _parse_memory_limit_gib = fun limit =>
  if std.is_string limit && std.string.is_match "^[1-9][0-9]*G$" limit then
    let num_str = std.string.substring 0 (std.string.length limit - 1) limit in
    std.string.to_number num_str
  else
    std.fail_with "compute-budget: expected memory limit in '<N>G' GiB format, got '%{std.to_string limit}'"
in

let _get_or = fun field fallback record =>
  if std.record.has_field field record then
    std.record.get field record
  else
    fallback
in

let _allocated_vcpus = fun budget =>
  budget.mantle_max_jobs
  + budget.p2p_builder_max_jobs
  + budget.compute_agent_max_vcpus
  + budget.slurm_reserved_vcpus
in

let _headroom_vcpus = fun budget =>
  budget.host_vcpus - _allocated_vcpus budget
in

let _allocated_memory_gib = fun budget =>
  (_get_or "mantle_memory_gib" 0 budget)
  + (_get_or "p2p_builder_memory_gib" 0 budget)
  + (_get_or "compute_agent_memory_gib" 0 budget)
  + (_get_or "slurm_reserved_memory_gib" 0 budget)
in

let _headroom_memory_gib = fun budget =>
  budget.host_memory_gib - _allocated_memory_gib budget
in

let _validate_host_compute_budget = fun b =>
  if !(std.is_record b) then
    'Error { message = "HostComputeBudget must be a record" }
  else if !(std.record.has_field "host_vcpus" b) || !(_is_valid_host_vcpus b.host_vcpus) then
    'Error { message = "HostComputeBudget.host_vcpus must be an integer in 1..=%{std.to_string _max_host_vcpus}" }
  else if !(std.record.has_field "host_memory_gib" b) || !(_is_positive_int b.host_memory_gib) then
    'Error { message = "HostComputeBudget.host_memory_gib must be a positive integer (>= 1)" }
  else if !(std.record.has_field "mantle_max_jobs" b) || !(_is_positive_int b.mantle_max_jobs) then
    'Error { message = "HostComputeBudget.mantle_max_jobs must be a positive integer (>= 1)" }
  else if !(std.record.has_field "p2p_builder_max_jobs" b) || !(_is_non_neg_int b.p2p_builder_max_jobs) then
    'Error { message = "HostComputeBudget.p2p_builder_max_jobs must be a non-negative integer (>= 0)" }
  else if !(std.record.has_field "compute_agent_max_vcpus" b) || !(_is_non_neg_int b.compute_agent_max_vcpus) then
    'Error { message = "HostComputeBudget.compute_agent_max_vcpus must be a non-negative integer (>= 0)" }
  else if !(std.record.has_field "slurm_reserved_vcpus" b) || !(_is_non_neg_int b.slurm_reserved_vcpus) then
    'Error { message = "HostComputeBudget.slurm_reserved_vcpus must be a non-negative integer (>= 0)" }
  else
    let mantle_mem = _get_or "mantle_memory_gib" 0 b in
    let p2p_mem = _get_or "p2p_builder_memory_gib" 0 b in
    let compute_mem = _get_or "compute_agent_memory_gib" 0 b in
    let slurm_mem = _get_or "slurm_reserved_memory_gib" 0 b in
    let chunk_affinity = _get_or "chunk_affinity_enabled" true b in
    let fifo_path = _get_or "jobserver_fifo_path" _default_jobserver_fifo b in
    let jobserver_group = _get_or "jobserver_group" _default_jobserver_group b in
    let allow_oversubscribe = _get_or "allow_oversubscribe" false b in
    let total_vcpus =
      b.mantle_max_jobs
      + b.p2p_builder_max_jobs
      + b.compute_agent_max_vcpus
      + b.slurm_reserved_vcpus
    in
    let total_mem = mantle_mem + p2p_mem + compute_mem + slurm_mem in
    if !(_is_non_neg_int mantle_mem) then
      'Error { message = "HostComputeBudget.mantle_memory_gib must be a non-negative integer (>= 0)" }
    else if !(_is_non_neg_int p2p_mem) then
      'Error { message = "HostComputeBudget.p2p_builder_memory_gib must be a non-negative integer (>= 0)" }
    else if !(_is_non_neg_int compute_mem) then
      'Error { message = "HostComputeBudget.compute_agent_memory_gib must be a non-negative integer (>= 0)" }
    else if !(_is_non_neg_int slurm_mem) then
      'Error { message = "HostComputeBudget.slurm_reserved_memory_gib must be a non-negative integer (>= 0)" }
    else if !(std.is_bool chunk_affinity) then
      'Error { message = "HostComputeBudget.chunk_affinity_enabled must be a Bool" }
    else if !(std.is_bool allow_oversubscribe) then
      'Error { message = "HostComputeBudget.allow_oversubscribe must be a Bool" }
    else if !(_is_valid_unix_name jobserver_group) then
      'Error { message = "HostComputeBudget.jobserver_group must be a valid Unix group name" }
    else if !(_is_valid_jobserver_fifo fifo_path) then
      _validate_jobserver_fifo fifo_path
    else if b.mantle_max_jobs > b.host_vcpus || b.p2p_builder_max_jobs > b.host_vcpus || b.compute_agent_max_vcpus > b.host_vcpus || b.slurm_reserved_vcpus > b.host_vcpus then
      'Error {
        message = "HostComputeBudget single-plane vCPU cap exceeds host_vcpus (%{std.to_string b.host_vcpus})",
      }
    else if mantle_mem > b.host_memory_gib || p2p_mem > b.host_memory_gib || compute_mem > b.host_memory_gib || slurm_mem > b.host_memory_gib then
      'Error {
        message = "HostComputeBudget single-plane memory cap exceeds host_memory_gib (%{std.to_string b.host_memory_gib} GiB)",
      }
    else if !allow_oversubscribe && total_vcpus > b.host_vcpus then
      'Error {
        message = "HostComputeBudget vCPU oversubscription: mantle_max_jobs(%{std.to_string b.mantle_max_jobs}) + p2p_builder_max_jobs(%{std.to_string b.p2p_builder_max_jobs}) + compute_agent_max_vcpus(%{std.to_string b.compute_agent_max_vcpus}) + slurm_reserved_vcpus(%{std.to_string b.slurm_reserved_vcpus}) = %{std.to_string total_vcpus} > host_vcpus(%{std.to_string b.host_vcpus})",
      }
    else if !allow_oversubscribe && total_mem > b.host_memory_gib then
      'Error {
        message = "HostComputeBudget memory oversubscription: mantle(%{std.to_string mantle_mem}) + p2p(%{std.to_string p2p_mem}) + compute_agent(%{std.to_string compute_mem}) + slurm(%{std.to_string slurm_mem}) = %{std.to_string total_mem} GiB > host_memory_gib(%{std.to_string b.host_memory_gib} GiB)",
      }
    else
      'Ok
in

let _is_valid_host_compute_budget = fun b =>
  _validate_host_compute_budget b
  |> match {
    'Ok => true,
    'Error _ => false,
  }
in

let _HostComputeBudgetSchema = {
  host_vcpus | _HostVcpus,
  host_memory_gib | _PositiveInt,
  mantle_max_jobs | _PositiveInt,
  p2p_builder_max_jobs | _NonNegInt,
  compute_agent_max_vcpus | _NonNegInt,
  slurm_reserved_vcpus | _NonNegInt,
  mantle_memory_gib | _NonNegInt | default = 0,
  p2p_builder_memory_gib | _NonNegInt | default = 0,
  compute_agent_memory_gib | _NonNegInt | default = 0,
  slurm_reserved_memory_gib | _NonNegInt | default = 0,
  chunk_affinity_enabled | Bool | default = true,
  jobserver_fifo_path | _JobserverFifoPath | default = _default_jobserver_fifo,
  jobserver_group | _UnixName | default = _default_jobserver_group,
  allow_oversubscribe | Bool | default = false,
}
in

let _HostComputeBudget =
  std.contract.custom (fun label value =>
    let checked = std.contract.apply _HostComputeBudgetSchema label value in
    _validate_host_compute_budget checked
    |> match {
      'Ok => 'Ok checked,
      'Error e =>
        label
        |> std.contract.label.with_message e.message
        |> std.contract.blame,
    }
  )
in

# Standardized environment variables emitted for a validated HostComputeBudget.
# Emits ONLY the 3 real runtime variables consumed by Mantle's mantled daemon.
let _scheduler_env_vars = fun budget =>
  let b = budget | _HostComputeBudget in
  {
    MANTLE_GLOBAL_SCHEDULER_MAX_JOBS = std.to_string b.mantle_max_jobs,
    MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO = b.jobserver_fifo_path,
    MANTLE_CHUNK_AFFINITY_ENABLED = if b.chunk_affinity_enabled then "1" else "0",
  }
in

# Standardized environment variables for an individual service plane sharing
# the host-wide GlobalBuildScheduler jobserver FIFO and concurrency envelope.
# Emits ONLY the 3 real runtime variables consumed by Mantle's mantled daemon.
let _plane_scheduler_env_vars = fun opts =>
  let max_jobs = (_get_or "global_scheduler_max_jobs" 8 opts) | _PositiveInt in
  let fifo_path = (_get_or "jobserver_fifo_path" _default_jobserver_fifo opts) | _JobserverFifoPath in
  let chunk_affinity = (_get_or "chunk_affinity_enabled" true opts) | Bool in
  {
    MANTLE_GLOBAL_SCHEDULER_MAX_JOBS = std.to_string max_jobs,
    MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO = fifo_path,
    MANTLE_CHUNK_AFFINITY_ENABLED = if chunk_affinity then "1" else "0",
  }
in

let _env_record_to_systemd_list = fun env_rec =>
  env_rec
  |> std.record.fields
  |> std.array.sort std.string.compare
  |> std.array.map (fun k => "%{k}=%{std.record.get k env_rec}")
in

# Calibrated compute budget preset for `aspen3`:
# - Hardware: ASUS ROG Flow Z13 GZ302EAC, AMD Strix Halo Ryzen AI MAX+ 395
#   (16C/32T = 32 vCPUs, 128 GiB unified RAM).
# - Planes:
#   * mantle-fleet (`max_concurrency = 8`, remote_builders `max_jobs = 8`): 8 vCPUs, 24 GiB
#   * p2p-builder-pool (`lend_cpus = 4`, `lend_memory = "8G"`, `lend_jobs = 2`): 4 vCPUs, 8 GiB
#   * aspen-compute-agent (`workstation-burst-compute`): 8 vCPUs, 48 GiB
#   * slurm worker reservation: 8 vCPUs, 32 GiB
# - Totals: 28 / 32 vCPUs (4 vCPUs desktop/OS headroom), 112 / 128 GiB (16 GiB ZFS/OS headroom).
let _aspen3_default_budget | _HostComputeBudget = {
  host_vcpus = 32,
  host_memory_gib = 128,
  mantle_max_jobs = 8,
  p2p_builder_max_jobs = 4,
  compute_agent_max_vcpus = 8,
  slurm_reserved_vcpus = 8,
  mantle_memory_gib = 24,
  p2p_builder_memory_gib = 8,
  compute_agent_memory_gib = 48,
  slurm_reserved_memory_gib = 32,
  chunk_affinity_enabled = true,
  jobserver_fifo_path = _default_jobserver_fifo,
  allow_oversubscribe = false,
}
in

# ---------------------------------------------------------------------------
# Self-contained contract tests (positive PASS + negative REJECT proofs)
# ---------------------------------------------------------------------------

let _assert_error_contains = fun res needle =>
  res
  |> match {
    'Ok => false,
    'Error e => std.string.contains needle e.message,
  }
in

let _minimal_budget | _HostComputeBudget = {
  host_vcpus = 16,
  host_memory_gib = 64,
  mantle_max_jobs = 6,
  p2p_builder_max_jobs = 2,
  compute_agent_max_vcpus = 4,
  slurm_reserved_vcpus = 2,
}
in

let _oversubscribed_explicit | _HostComputeBudget = {
  host_vcpus = 16,
  host_memory_gib = 64,
  mantle_max_jobs = 8,
  p2p_builder_max_jobs = 4,
  compute_agent_max_vcpus = 8,
  slurm_reserved_vcpus = 4,
  mantle_memory_gib = 32,
  p2p_builder_memory_gib = 16,
  compute_agent_memory_gib = 32,
  slurm_reserved_memory_gib = 16,
  allow_oversubscribe = true,
}
in

let _aspen3_env = _scheduler_env_vars _aspen3_default_budget in
let _affinity_off_env =
  _scheduler_env_vars (
    {
      host_vcpus = 16,
      host_memory_gib = 64,
      mantle_max_jobs = 4,
      p2p_builder_max_jobs = 2,
      compute_agent_max_vcpus = 4,
      slurm_reserved_vcpus = 2,
      chunk_affinity_enabled = false,
    }
  )
in
let _plane_env =
  _plane_scheduler_env_vars {
    global_scheduler_max_jobs = 8,
    jobserver_fifo_path = _default_jobserver_fifo,
    chunk_affinity_enabled = true,
  }
in
let _plane_systemd_env = _env_record_to_systemd_list _plane_env in

let _base_raw_budget = {
  host_vcpus | default = 32,
  host_memory_gib | default = 128,
  mantle_max_jobs | default = 8,
  p2p_builder_max_jobs | default = 4,
  compute_agent_max_vcpus | default = 8,
  slurm_reserved_vcpus | default = 8,
  mantle_memory_gib | default = 24,
  p2p_builder_memory_gib | default = 8,
  compute_agent_memory_gib | default = 48,
  slurm_reserved_memory_gib | default = 32,
  chunk_affinity_enabled | default = true,
  jobserver_fifo_path | default = _default_jobserver_fifo,
  allow_oversubscribe | default = false,
}
in

let _tests =
  [
    # Positive JobserverFifoPath & path helpers
    _default_jobserver_fifo == "/run/mantle-scheduler/jobserver.fifo",
    _is_valid_jobserver_fifo _default_jobserver_fifo,
    _is_valid_jobserver_fifo "/run/mantle-scheduler/custom.fifo",
    _is_valid_jobserver_fifo "/run/onix/sched/jobserver-v1.fifo",
    _jobserver_runtime_dir _default_jobserver_fifo == "/run/mantle-scheduler",
    _jobserver_read_write_path _default_jobserver_fifo == "-/run/mantle-scheduler",
    _jobserver_tmpfiles_rule _default_jobserver_fifo == "d /run/mantle-scheduler 2775 root wheel -",
    _jobserver_tmpfiles_rule_with_group _default_jobserver_fifo "brittonr" == "d /run/mantle-scheduler 2775 root brittonr -",
    _jobserver_tmpfiles_entry _default_jobserver_fifo == "d /run/mantle-scheduler 2775 root wheel -",
    _jobserver_tmpfiles_z_rule _default_jobserver_fifo == "z /run/mantle-scheduler 2775 root wheel -",
    _jobserver_tmpfiles_z_rule_with_group _default_jobserver_fifo "brittonr" == "z /run/mantle-scheduler 2775 root brittonr -",
    _jobserver_tmpfiles_entries _default_jobserver_fifo
    == [
      "d /run/mantle-scheduler 2775 root wheel -",
      "z /run/mantle-scheduler 2775 root wheel -",
    ],
    _jobserver_tmpfiles_entries_with_group "/run/onix/sched/jobserver-v1.fifo" "wheel"
    == [
      "d /run/onix/sched 2775 root wheel -",
      "z /run/onix/sched 2775 root wheel -",
    ],
    _jobserver_fifo_tmpfiles_z_rule _default_jobserver_fifo "brittonr" "wheel"
    == "z /run/mantle-scheduler/jobserver.fifo 0660 brittonr wheel -",
    _jobserver_daemon_tmpfiles_entries _default_jobserver_fifo "brittonr" "wheel"
    == [
      "d /run/mantle-scheduler 2775 root wheel -",
      "z /run/mantle-scheduler 2775 root wheel -",
      "z /run/mantle-scheduler/jobserver.fifo 0660 brittonr wheel -",
    ],
    _jobserver_tmpfiles_exec_start_pre _default_jobserver_fifo
    == "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=/run/mantle-scheduler",
    _jobserver_nixos_tmpfiles_rule _default_jobserver_fifo "wheel" == "d /run/mantle-scheduler 2775 root wheel - -",
    _parse_memory_limit_gib "8G" == 8,
    _parse_memory_limit_gib "128G" == 128,

    # Positive HostComputeBudget & aspen3 preset checks
    _is_valid_host_compute_budget _aspen3_default_budget,
    _aspen3_default_budget.host_vcpus == 32,
    _aspen3_default_budget.host_memory_gib == 128,
    _aspen3_default_budget.mantle_max_jobs == 8,
    _aspen3_default_budget.p2p_builder_max_jobs == 4,
    _aspen3_default_budget.compute_agent_max_vcpus == 8,
    _aspen3_default_budget.slurm_reserved_vcpus == 8,
    _aspen3_default_budget.chunk_affinity_enabled == true,
    _aspen3_default_budget.allow_oversubscribe == false,
    _aspen3_default_budget.jobserver_fifo_path == "/run/mantle-scheduler/jobserver.fifo",
    _allocated_vcpus _aspen3_default_budget == 28,
    _headroom_vcpus _aspen3_default_budget == 4,
    _allocated_memory_gib _aspen3_default_budget == 112,
    _headroom_memory_gib _aspen3_default_budget == 16,

    # Positive defaults & explicit allow_oversubscribe checks
    _minimal_budget.chunk_affinity_enabled == true,
    _minimal_budget.allow_oversubscribe == false,
    _minimal_budget.jobserver_fifo_path == "/run/mantle-scheduler/jobserver.fifo",
    _minimal_budget.mantle_memory_gib == 0,
    _allocated_vcpus _minimal_budget == 14,
    _is_valid_host_compute_budget _oversubscribed_explicit,
    _allocated_vcpus _oversubscribed_explicit == 24,
    _allocated_memory_gib _oversubscribed_explicit == 96,

    # Positive scheduler_env_vars & systemd list helpers (ONLY the 3 real Mantle-consumed vars)
    _aspen3_env.MANTLE_GLOBAL_SCHEDULER_MAX_JOBS == "8",
    _aspen3_env.MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO == "/run/mantle-scheduler/jobserver.fifo",
    _aspen3_env.MANTLE_CHUNK_AFFINITY_ENABLED == "1",
    !(std.record.has_field "ONIX_COMPUTE_PLANE_BUDGET_VCPUS" _aspen3_env),
    std.array.length (std.record.fields _aspen3_env) == 3,
    _affinity_off_env.MANTLE_CHUNK_AFFINITY_ENABLED == "0",
    _affinity_off_env.MANTLE_GLOBAL_SCHEDULER_MAX_JOBS == "4",
    !(std.record.has_field "ONIX_COMPUTE_PLANE_BUDGET_VCPUS" _affinity_off_env),
    !(std.record.has_field "ONIX_COMPUTE_PLANE_BUDGET_VCPUS" _plane_env),
    _plane_systemd_env
    == [
      "MANTLE_CHUNK_AFFINITY_ENABLED=1",
      "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/mantle-scheduler/jobserver.fifo",
      "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=8",
    ],

    # Negative JobserverFifoPath rejections
    !(_is_valid_jobserver_fifo "/tmp/mantle-scheduler/jobserver.fifo"),
    !(_is_valid_jobserver_fifo "/var/run/mantle-scheduler/jobserver.fifo"),
    !(_is_valid_jobserver_fifo "/run/jobserver.fifo"),
    !(_is_valid_jobserver_fifo "/run/mantle-scheduler/../escape/jobserver.fifo"),
    !(_is_valid_jobserver_fifo "/run/mantle-scheduler/job server.fifo"),
    !(_is_valid_jobserver_fifo "/run/secrets/jobserver.fifo"),
    !(_is_valid_jobserver_fifo "/run/mantle-scheduler/"),
    _assert_error_contains
      (_validate_jobserver_fifo "/tmp/bad.fifo")
      "JobserverFifoPath violation",
    _assert_error_contains
      (_validate_jobserver_fifo "/run/mantle-scheduler/../bad.fifo")
      "JobserverFifoPath violation",

    # Negative anti-oversubscription & range rejections
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { compute_agent_max_vcpus = 16 }))
      "vCPU oversubscription",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { slurm_reserved_vcpus = 13 }))
      "vCPU oversubscription",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { compute_agent_memory_gib = 80 }))
      "memory oversubscription",
    _assert_error_contains
      (
        _validate_host_compute_budget (
          _base_raw_budget
          & {
            allow_oversubscribe = true,
            compute_agent_memory_gib = 256,
          }
        )
      )
      "single-plane memory cap exceeds host_memory_gib",
    _assert_error_contains
      (
        _validate_host_compute_budget (
          _base_raw_budget
          & {
            allow_oversubscribe = true,
            mantle_max_jobs = 64,
          }
        )
      )
      "single-plane vCPU cap exceeds host_vcpus",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { host_vcpus = 0 }))
      "host_vcpus",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { host_memory_gib = 0 }))
      "host_memory_gib",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { mantle_max_jobs = 0 }))
      "mantle_max_jobs",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { p2p_builder_max_jobs = -1 }))
      "p2p_builder_max_jobs",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { mantle_max_jobs = 2.5 }))
      "mantle_max_jobs",
    _assert_error_contains
      (_validate_host_compute_budget (_base_raw_budget & { jobserver_fifo_path = "/tmp/bad.fifo" }))
      "JobserverFifoPath violation",
  ]
  |> std.test.assert_all
in

{
  # Canonical constants
  default_jobserver_dir = _default_jobserver_dir,
  default_jobserver_fifo = _default_jobserver_fifo,
  default_jobserver_owner = _default_jobserver_owner,
  default_jobserver_group = _default_jobserver_group,
  max_host_vcpus = _max_host_vcpus,

  # Predicates & validators
  is_valid_unix_name = _is_valid_unix_name,
  is_valid_jobserver_fifo = _is_valid_jobserver_fifo,
  validate_jobserver_fifo = _validate_jobserver_fifo,
  is_valid_host_compute_budget = _is_valid_host_compute_budget,
  validate_host_compute_budget = _validate_host_compute_budget,

  # Pure helpers
  jobserver_runtime_dir = _jobserver_runtime_dir,
  jobserver_read_write_path = _jobserver_read_write_path,
  jobserver_tmpfiles_rule = _jobserver_tmpfiles_rule,
  jobserver_tmpfiles_rule_with_group = _jobserver_tmpfiles_rule_with_group,
  jobserver_tmpfiles_entry = _jobserver_tmpfiles_entry,
  jobserver_tmpfiles_z_rule = _jobserver_tmpfiles_z_rule,
  jobserver_tmpfiles_z_rule_with_group = _jobserver_tmpfiles_z_rule_with_group,
  jobserver_tmpfiles_entries = _jobserver_tmpfiles_entries,
  jobserver_tmpfiles_entries_with_group = _jobserver_tmpfiles_entries_with_group,
  jobserver_fifo_tmpfiles_z_rule = _jobserver_fifo_tmpfiles_z_rule,
  jobserver_daemon_tmpfiles_entries = _jobserver_daemon_tmpfiles_entries,
  jobserver_tmpfiles_exec_start_pre = _jobserver_tmpfiles_exec_start_pre,
  jobserver_nixos_tmpfiles_rule = _jobserver_nixos_tmpfiles_rule,
  parse_memory_limit_gib = _parse_memory_limit_gib,
  allocated_vcpus = _allocated_vcpus,
  headroom_vcpus = _headroom_vcpus,
  allocated_memory_gib = _allocated_memory_gib,
  headroom_memory_gib = _headroom_memory_gib,
  scheduler_env_vars = _scheduler_env_vars,
  plane_scheduler_env_vars = _plane_scheduler_env_vars,
  env_record_to_systemd_list = _env_record_to_systemd_list,

  # Compile-time Nickel contracts
  JobserverFifoPath = _JobserverFifoPath,
  HostComputeBudget = _HostComputeBudget,

  # Calibrated host presets
  aspen3_default_budget = _aspen3_default_budget,

  # Self-contained contract tests
  tests = _tests,
}
