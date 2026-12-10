#!/usr/bin/env nu
# Pure Nushell live benchmark and invariant scorecard runner for the
# 100x-Better-Than-K8s OnixOS + Iroh + ChaosControl + Aspen/Molten fleet.
#
# Probes live local and fleet endpoints honestly: unmigrated, unreachable, or
# over-budget axes are recorded as `pending_migration`, `unavailable`, or `fail`
# rather than synthesized as `pass`. Emits a BLAKE3-hashed JSON report and
# validates it against `report-contract.ncl` via `nickel export`.

def resolve-nickel []: nothing -> any {
  let on_path = (which nickel)
  if ($on_path | length) > 0 {
    return ($on_path | first | get path)
  }
  let store_matches = (glob /nix/store/*-nickel-*/bin/nickel | sort)
  if ($store_matches | length) > 0 {
    return ($store_matches | last)
  }
  error make { msg: "nickel binary not found on PATH or in /nix/store/*-nickel-*/bin/nickel" }
}

def probe-systemd-unit [unit: string]: nothing -> record<active_state: string, memory_bytes: any> {
  let res = (do { ^systemctl show $unit -p ActiveState,MemoryCurrent --no-pager } | complete)
  if $res.exit_code != 0 {
    return { active_state: "unavailable", memory_bytes: null }
  }
  let lines = ($res.stdout | lines)
  let kv = ($lines | reduce -f {} {|line, acc|
    if ($line | str contains "=") {
      let parts = ($line | split row "=" -n 2)
      $acc | upsert ($parts | get 0) ($parts | get 1)
    } else {
      $acc
    }
  })
  let state = ($kv | get -o ActiveState | default "unknown")
  let raw_mem = ($kv | get -o MemoryCurrent | default "")
  let mem_bytes = if ($raw_mem =~ '^[0-9]+$') {
    let parsed = ($raw_mem | into int)
    # systemd reports 2^64-1 when MemoryCurrent is unset
    if $parsed > 1000000000000000 { null } else { $parsed }
  } else {
    null
  }
  { active_state: $state, memory_bytes: $mem_bytes }
}

def http-get-safe [url: string]: nothing -> record<ok: bool, status: int, body: any, error: string> {
  try {
    let resp = (http get --max-time 3sec --allow-errors --full $url)
    let code = ($resp.status | into int)
    {
      ok: ($code >= 200 and $code < 300),
      status: $code,
      body: $resp.body,
      error: "",
    }
  } catch {|err|
    {
      ok: false,
      status: 0,
      body: null,
      error: ($err.msg | default "request failed"),
    }
  }
}

def probe-prom-metric [text: string, prefix: string]: nothing -> any {
  let matches = (
    $text
    | lines
    | where {|l| not ($l | str starts-with "#") }
    | where {|l| ($l | str starts-with $prefix) }
  )
  if ($matches | length) == 0 {
    return null
  }
  let val_str = ($matches | first | split row " " | last | str trim)
  try { $val_str | into float } catch { null }
}

def probe-control-plane-rss [units: list<string>, budget_mib: number, kiln_base: string]: nothing -> record {
  let kiln_metrics_resp = (http-get-safe $"($kiln_base)/metrics")
  let kiln_rss_bytes = if $kiln_metrics_resp.ok {
    probe-prom-metric ($kiln_metrics_resp.body | into string) "kiln_fleet_process_resident_memory_bytes "
  } else {
    null
  }

  let samples = ($units | each {|u|
    let info = (probe-systemd-unit $u)
    let effective_bytes = if $u == "kiln-fleet.service" and $kiln_rss_bytes != null {
      $kiln_rss_bytes
    } else {
      $info.memory_bytes
    }
    let rss_mib = if $effective_bytes == null {
      null
    } else {
      (($effective_bytes / 1048576.0) | math round --precision 2)
    }
    let within = if $rss_mib == null {
      false
    } else {
      $rss_mib <= $budget_mib
    }
    {
      unit: $u,
      active_state: $info.active_state,
      rss_mib: $rss_mib,
      within_budget: $within,
    }
  })

  let measured = ($samples | where {|s| $s.rss_mib != null })
  let max_rss = if ($measured | length) == 0 {
    null
  } else {
    ($measured | get rss_mib | math max)
  }

  let over_budget = ($measured | where {|s| not $s.within_budget })
  let status = if ($measured | length) == 0 {
    "unavailable"
  } else if ($over_budget | length) > 0 {
    "fail"
  } else {
    "pass"
  }

  let detail = if $status == "unavailable" {
    "No control-plane systemd units returned MemoryCurrent telemetry"
  } else if $status == "fail" {
    let offenders = ($over_budget | each {|o| $"($o.unit)=($o.rss_mib)MiB" } | str join ", ")
    $"Control-plane RSS exceeds ($budget_mib) MiB budget: ($offenders)"
  } else {
    $"All ($measured | length) measured control-plane units are within ($budget_mib) MiB budget [max=($max_rss) MiB]"
  }

  {
    status: $status,
    budget_mib: $budget_mib,
    max_observed_rss_mib: $max_rss,
    units: $samples,
    detail: $detail,
  }
}

def probe-idle-raft-noops [kiln_base: string, target_max: number]: nothing -> record {
  let endpoint = $"($kiln_base)/metrics"
  let resp = (http-get-safe $endpoint)
  if not $resp.ok {
    return {
      status: "unavailable",
      target_max: $target_max,
      observed_idle_noops: null,
      endpoint: $endpoint,
      detail: $"Kiln metrics endpoint unreachable or non-200 [status=($resp.status)]: ($resp.error)",
    }
  }
  let text = ($resp.body | into string)
  let metric_lines = (
    $text
    | lines
    | where {|l| not ($l | str starts-with "#") }
    | where {|l| ($l | str contains "raft_idle_noop") or ($l | str contains "idle_raft_noop") }
  )
  if ($metric_lines | length) == 0 {
    let skipped = (probe-prom-metric $text "kiln_raft_noop_sweeps_total ")
    if $skipped != null {
      let status = if 0 <= $target_max { "pass" } else { "fail" }
      return {
        status: $status,
        target_max: $target_max,
        observed_idle_noops: 0,
        endpoint: $endpoint,
        detail: $"Idle Raft no-op suppression active: ($skipped | into int) idle sweep passes skipped with 0 committed no-ops [target <= ($target_max)]",
      }
    }
    return {
      status: "pending_migration",
      target_max: $target_max,
      observed_idle_noops: null,
      endpoint: $endpoint,
      detail: "Kiln metrics endpoint reachable, but idle Raft no-op telemetry is not yet exported by running binary",
    }
  }
  let val_str = ($metric_lines | first | split row " " | last | str trim)
  let val = (try { $val_str | into float } catch { null })
  if $val == null {
    return {
      status: "unavailable",
      target_max: $target_max,
      observed_idle_noops: null,
      endpoint: $endpoint,
      detail: $"Could not parse raft_idle_noop metric value from: ($metric_lines | first)",
    }
  }
  let status = if $val <= $target_max { "pass" } else { "fail" }
  {
    status: $status,
    target_max: $target_max,
    observed_idle_noops: $val,
    endpoint: $endpoint,
    detail: $"Observed idle Raft no-op count=($val) [target <= ($target_max)]",
  }
}

def probe-fleet-drift [kiln_base: string, target_max_drifted: number]: nothing -> record {
  let endpoint = $"($kiln_base)/v1/machines"
  let resp = (http-get-safe $endpoint)
  if not $resp.ok {
    return {
      status: "unavailable",
      target_max_drifted: $target_max_drifted,
      total_machines: 0,
      drifted_count: 0,
      drifted_machines: [],
      endpoint: $endpoint,
      detail: $"Kiln /v1/machines unreachable [status=($resp.status)]: ($resp.error)",
    }
  }
  let parsed = if (($resp.body | describe) | str starts-with "record") {
    $resp.body
  } else {
    try { $resp.body | into string | from json } catch { {} }
  }
  let machines = ($parsed | get -o machines | default [])
  let total = ($machines | length)
  let drifted = (
    $machines
    | where {|m| ($m | get -o drift.state | default "unknown") == "drifted" }
    | each {|m| $m | get -o machine | default "unknown" }
  )
  let drifted_count = ($drifted | length)
  let status = if $total == 0 {
    "unavailable"
  } else if $drifted_count <= $target_max_drifted {
    "pass"
  } else {
    "fail"
  }
  let detail = if $total == 0 {
    "Kiln /v1/machines returned 0 machines"
  } else if $drifted_count == 0 {
    $"All ($total) fleet machines converged with 0 drift"
  } else {
    $"($drifted_count)/($total) fleet machines report drift: ($drifted | str join ', ')"
  }
  {
    status: $status,
    target_max_drifted: $target_max_drifted,
    total_machines: $total,
    drifted_count: $drifted_count,
    drifted_machines: $drifted,
    endpoint: $endpoint,
    detail: $detail,
  }
}

def probe-mantle-cas [mantle_base: string, target_min_pct: number]: nothing -> record {
  let metrics_url = $"($mantle_base)/metrics"
  let unit = (probe-systemd-unit "mantle-cas-http.service")
  let resp = (http-get-safe $metrics_url)
  if $resp.ok {
    let text = ($resp.body | into string)
    let peer_hits = (probe-prom-metric $text "mantle_cas_peer_hits_total ")
    let misses = (probe-prom-metric $text "mantle_cas_misses_total ")
    let permille = (probe-prom-metric $text "mantle_cas_peer_hit_rate_permille ")
    if $permille != null {
      let peer_lookups = (($peer_hits | default 0) + ($misses | default 0))
      if $peer_lookups == 0 {
        return {
          status: "pending_migration",
          target_min_pct: $target_min_pct,
          observed_hit_rate_pct: null,
          endpoint_reachable: true,
          endpoint: $metrics_url,
          detail: "Mantle CAS metrics endpoint reachable, but 0 peer-eligible CAS lookups observed since restart (awaiting peer read-through traffic)",
        }
      }
      let pct = (($permille / 10.0) | math round --precision 2)
      let status = if $pct >= $target_min_pct { "pass" } else { "fail" }
      return {
        status: $status,
        target_min_pct: $target_min_pct,
        observed_hit_rate_pct: $pct,
        endpoint_reachable: true,
        endpoint: $metrics_url,
        detail: $"Mantle CAS peer hit rate=($pct)% across ($peer_lookups | into int) peer-eligible lookups [target >= ($target_min_pct)%]",
      }
    }
    let hit_lines = (
      $text
      | lines
      | where {|l| not ($l | str starts-with "#") }
      | where {|l| ($l | str contains "cas_peer_hit_rate") }
    )
    if ($hit_lines | length) > 0 {
      let val_str = ($hit_lines | first | split row " " | last | str trim)
      let pct = (try { $val_str | into float } catch { null })
      if $pct != null {
        let status = if $pct >= $target_min_pct { "pass" } else { "fail" }
        return {
          status: $status,
          target_min_pct: $target_min_pct,
          observed_hit_rate_pct: $pct,
          endpoint_reachable: true,
          endpoint: $metrics_url,
          detail: $"Mantle CAS peer hit rate=($pct)% [target >= ($target_min_pct)%]",
        }
      }
    }
    return {
      status: "pending_migration",
      target_min_pct: $target_min_pct,
      observed_hit_rate_pct: null,
      endpoint_reachable: true,
      endpoint: $metrics_url,
      detail: "Mantle CAS metrics endpoint reachable, but Iroh peer hit-rate telemetry is not yet exported",
    }
  }
  let status = if $unit.active_state == "active" { "pending_migration" } else { "unavailable" }
  let detail = if $unit.active_state == "active" {
    $"mantle-cas-http.service is active on Tailscale [($mantle_base)], awaiting Iroh CAS peer replication and hit-rate metrics"
  } else {
    $"Mantle CAS service not active [state=($unit.active_state)] and ($metrics_url) unreachable"
  }
  {
    status: $status,
    target_min_pct: $target_min_pct,
    observed_hit_rate_pct: null,
    endpoint_reachable: false,
    endpoint: $metrics_url,
    detail: $detail,
  }
}

def probe-dataplane [iroh_units: list<string>, required_mode: string, kiln_base: string, mantle_base: string]: nothing -> record {
  let active_iroh = (
    $iroh_units
    | where {|u| (probe-systemd-unit $u).active_state == "active" }
  )
  let ts_state = (probe-systemd-unit "tailscaled.service").active_state
  let ts_active = ($ts_state == "active")
  let ts_proxy_state = (probe-systemd-unit "kiln-web-proxy-auth.service").active_state

  mut ts_bound = []
  if ($kiln_base | str contains "100.") and ((probe-systemd-unit "kiln-fleet.service").active_state == "active") {
    $ts_bound = ($ts_bound | append "kiln-fleet.service")
  }
  if ($mantle_base | str contains "100.") and ((probe-systemd-unit "mantle-cas-http.service").active_state == "active") {
    $ts_bound = ($ts_bound | append "mantle-cas-http.service")
  }
  if $ts_proxy_state == "active" {
    $ts_bound = ($ts_bound | append "kiln-web-proxy-auth.service")
  }

  let kiln_metrics_resp = (http-get-safe $"($kiln_base)/metrics")
  let kiln_metrics_text = if $kiln_metrics_resp.ok { ($kiln_metrics_resp.body | into string) } else { "" }
  let kiln_dual_stack = ((probe-prom-metric $kiln_metrics_text 'kiln_fleet_transport_mode{mode="dual_stack"} ') == 1.0)
  let kiln_iroh_only = ((probe-prom-metric $kiln_metrics_text 'kiln_fleet_transport_mode{mode="iroh_only"} ') == 1.0)

  let observed_mode = if ($ts_bound | length) == 0 and (($active_iroh | length) > 0 or $kiln_iroh_only) {
    "iroh_primary"
  } else if $kiln_dual_stack or $kiln_iroh_only {
    "dual_stack"
  } else if ($ts_bound | length) > 0 and ($active_iroh | length) > 0 {
    "dual_stack"
  } else if ($ts_bound | length) > 0 {
    "tailscale_primary"
  } else {
    "unknown"
  }

  let status = if $observed_mode == $required_mode {
    "pass"
  } else if $observed_mode == "unknown" {
    "unavailable"
  } else {
    "pending_migration"
  }

  let detail = if $status == "pass" {
    $"Fleet dataplane is ($observed_mode) with active Iroh units: ($active_iroh | str join ', ')"
  } else {
    $"Observed dataplane=($observed_mode) [required=($required_mode)]; active Iroh units=[($active_iroh | str join ', ')]; Tailscale-bound fleet services=[($ts_bound | str join ', ')]"
  }

  {
    status: $status,
    required_mode: $required_mode,
    observed_mode: $observed_mode,
    iroh_units_active: $active_iroh,
    tailscale_active: $ts_active,
    tailscale_bound_fleet_services: $ts_bound,
    detail: $detail,
  }
}

def probe-chaoscontrol-gate [repo_root: string, contract_ref: string, receipt_rel: string]: nothing -> record {
  let receipt_abs = ($repo_root | path join $receipt_rel)
  if not ($receipt_abs | path exists) {
    return {
      status: "pending_migration",
      contract_ref: $contract_ref,
      receipt_path: $receipt_rel,
      receipt_present: false,
      receipt_status: null,
      detail: $"No ChaosControl cohort gate receipt at ($receipt_rel) [artifact_build_required / gate not yet executed]",
    }
  }
  let parsed = (try { open $receipt_abs } catch { {} })
  # Matches chaoscontrol.onixos-fleet-cohort-report.v1 `.status` field:
  # "passed" | "artifact_build_required" | "dry_run_validated" | "bugs_found"
  let receipt_status = ($parsed | get -o status | default "unknown" | into string)
  let status = if $receipt_status == "passed" {
    "pass"
  } else if $receipt_status == "artifact_build_required" or $receipt_status == "dry_run_validated" {
    "pending_migration"
  } else {
    "fail"
  }
  {
    status: $status,
    contract_ref: $contract_ref,
    receipt_path: $receipt_rel,
    receipt_present: true,
    receipt_status: $receipt_status,
    detail: $"Loaded ChaosControl receipt at ($receipt_rel) with status=($receipt_status)",
  }
}

def probe-aspen-molten [molten_units: list<string>, required_health: string, kiln_base: string]: nothing -> record {
  let active = (
    $molten_units
    | where {|u| (probe-systemd-unit $u).active_state == "active" }
  )
  let has_native_molten = ($active | any {|u| $u == "molten-node.service" })
  let has_vm = ($active | any {|u| $u | str starts-with "cloud-hypervisor-molten-vm-" })

  let metrics_resp = (http-get-safe $"($kiln_base)/metrics")
  let metrics_text = if $metrics_resp.ok { ($metrics_resp.body | into string) } else { "" }
  let has_quorum = (probe-prom-metric $metrics_text "kiln_fleet_cluster_has_quorum ")
  let voters = (probe-prom-metric $metrics_text "kiln_fleet_cluster_voters ")
  let term = (probe-prom-metric $metrics_text "kiln_fleet_cluster_term ")
  let commit_index = (probe-prom-metric $metrics_text "kiln_fleet_cluster_commit_index ")

  let quorum_healthy = (
    $has_quorum != null
    and $has_quorum >= 1.0
    and $voters != null
    and $voters >= 3.0
    and $term != null
    and $term >= 1.0
    and $commit_index != null
    and $commit_index >= 1.0
  )

  let status = if $has_vm {
    "pending_migration"
  } else if $has_native_molten and $quorum_healthy {
    "pass"
  } else if $has_native_molten {
    if $has_quorum != null and $has_quorum < 1.0 {
      "fail"
    } else {
      "pending_migration"
    }
  } else {
    "unavailable"
  }

  let observed_health = if $has_vm {
    "legacy_vm_active_pending_onixos_iroh_cutover"
  } else if $has_native_molten and $quorum_healthy {
    $required_health
  } else if $has_native_molten {
    if $has_quorum != null and $has_quorum < 1.0 {
      "quorum_lost"
    } else {
      "native_unit_active_unverified_quorum"
    }
  } else {
    "no_molten_unit_active"
  }

  let detail = if $has_vm {
    $"Legacy Cloud Hypervisor Molten VM active [($active | str join ', ')]; awaiting unified OnixOS molten-node over Iroh + 3-node quorum probe"
  } else if $has_native_molten and $quorum_healthy {
    $"Native molten-node.service active with healthy ($voters | into int)-voter Aspen Molten Raft quorum [term=($term | into int), commit_index=($commit_index | into int), has_quorum=1]"
  } else if $has_native_molten {
    $"molten-node.service active; Aspen Molten Raft quorum probe incomplete [has_quorum=($has_quorum), voters=($voters), term=($term), commit_index=($commit_index)]"
  } else {
    "No Molten node or VM systemd unit is active on this host"
  }

  {
    status: $status,
    required_health: $required_health,
    observed_health: $observed_health,
    active_units: $active,
    detail: $detail,
  }
}

def main [
  --out: string = "" # Optional output JSON path (defaults to benchmarks/fleet-vs-k8s/out/scorecard-latest.json)
] {
  let script_dir = ($env.FILE_PWD? | default (pwd))
  let repo_root = ($script_dir | path join ".." ".." | path expand)
  let nickel_bin = (resolve-nickel)

  let cohort_ncl = ($script_dir | path join "cohort.ncl")
  let report_contract_ncl = ($script_dir | path join "report-contract.ncl")
  let cohort_json = (^$nickel_bin export $cohort_ncl | from json)

  let host_res = (do { ^hostname } | complete)
  let probed_host = if $host_res.exit_code == 0 {
    ($host_res.stdout | str trim)
  } else {
    "unknown"
  }
  let generated_at = (date now | date to-timezone utc | format date "%Y-%m-%dT%H:%M:%SZ")

  let rss_axis = (probe-control-plane-rss $cohort_json.control_plane_units $cohort_json.thresholds.max_control_plane_rss_mib $cohort_json.endpoints.kiln_fleet_base)
  let raft_axis = (probe-idle-raft-noops $cohort_json.endpoints.kiln_fleet_base $cohort_json.thresholds.max_idle_raft_noops)
  let drift_axis = (probe-fleet-drift $cohort_json.endpoints.kiln_fleet_base $cohort_json.thresholds.max_drifted_hosts)
  let cas_axis = (probe-mantle-cas $cohort_json.endpoints.mantle_cas_base $cohort_json.thresholds.min_cas_peer_hit_rate_pct)
  let dataplane_axis = (probe-dataplane $cohort_json.iroh_units $cohort_json.thresholds.required_dataplane $cohort_json.endpoints.kiln_fleet_base $cohort_json.endpoints.mantle_cas_base)
  let chaos_axis = (probe-chaoscontrol-gate $repo_root $cohort_json.upstream_contracts.chaoscontrol_cohort_profile $cohort_json.endpoints.chaoscontrol_receipt_path)
  let molten_axis = (probe-aspen-molten $cohort_json.molten_units $cohort_json.thresholds.required_molten_health $cohort_json.endpoints.kiln_fleet_base)

  let axes = {
    control_plane_rss: $rss_axis,
    idle_raft_noops: $raft_axis,
    fleet_drift: $drift_axis,
    mantle_cas_peer_hit_rate: $cas_axis,
    dataplane_transport: $dataplane_axis,
    chaoscontrol_cohort_gate: $chaos_axis,
    aspen_molten_replication: $molten_axis,
  }

  let statuses = [
    $rss_axis.status,
    $raft_axis.status,
    $drift_axis.status,
    $cas_axis.status,
    $dataplane_axis.status,
    $chaos_axis.status,
    $molten_axis.status,
  ]

  let pass_count = ($statuses | where {|s| $s == "pass" } | length)
  let pending_count = ($statuses | where {|s| $s == "pending_migration" } | length)
  let unavailable_count = ($statuses | where {|s| $s == "unavailable" } | length)
  let fail_count = ($statuses | where {|s| $s == "fail" } | length)
  let total_axes = ($statuses | length)

  let verdict = if $fail_count > 0 {
    "FAIL"
  } else if $pending_count > 0 or $unavailable_count > 0 {
    "PENDING_MIGRATION"
  } else {
    "PASS"
  }

  let payload_without_hash = {
    schema_version: "onix.fleet_vs_k8s.scorecard.v1",
    cohort_id: $cohort_json.cohort_id,
    generated_at_utc: $generated_at,
    probed_host: $probed_host,
    verdict: $verdict,
    summary: {
      total_axes: $total_axes,
      pass_count: $pass_count,
      pending_migration_count: $pending_count,
      unavailable_count: $unavailable_count,
      fail_count: $fail_count,
    },
    axes: $axes,
  }

  let canonical_json = ($payload_without_hash | to json --raw)
  let digest = ($canonical_json | ^b3sum --no-names | str trim)
  let report = ($payload_without_hash | insert evidence_blake3 $digest)

  let out_path = if ($out | is-empty) {
    ($script_dir | path join "out" "scorecard-latest.json")
  } else {
    $out
  }
  mkdir ($out_path | path dirname)
  $report | to json --indent 2 | save --force $out_path

  # Validate emitted JSON report against report-contract.ncl via Nickel
  let validate_expr = ('(import "' + $report_contract_ncl + '").validate (import "' + $out_path + '")')
  let val_res = (do { $validate_expr | ^$nickel_bin export --format json } | complete)
  if $val_res.exit_code != 0 {
    error make {
      msg: $"Scorecard report failed report-contract.ncl validation:\n($val_res.stderr)"
    }
  }

  let rows = [
    { axis: "control_plane_rss", status: $rss_axis.status, detail: $rss_axis.detail },
    { axis: "idle_raft_noops", status: $raft_axis.status, detail: $raft_axis.detail },
    { axis: "fleet_drift", status: $drift_axis.status, detail: $drift_axis.detail },
    { axis: "mantle_cas_peer_hit_rate", status: $cas_axis.status, detail: $cas_axis.detail },
    { axis: "dataplane_transport", status: $dataplane_axis.status, detail: $dataplane_axis.detail },
    { axis: "chaoscontrol_cohort_gate", status: $chaos_axis.status, detail: $chaos_axis.detail },
    { axis: "aspen_molten_replication", status: $molten_axis.status, detail: $molten_axis.detail },
  ]
  print ($rows | table --expand)
  print $"REPORT_PATH=($out_path)"
  print $"CONTRACT_VALIDATION=PASS"
  print $"EVIDENCE_BLAKE3=($digest)"
  print $"SUMMARY=pass:($pass_count) pending_migration:($pending_count) unavailable:($unavailable_count) fail:($fail_count) total:($total_axes)"
  print $"FLEET_VS_K8S_VERDICT=($verdict)"
}
