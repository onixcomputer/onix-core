# Typed Nickel validation contract for emitted 100x-vs-K8s scorecard reports.
#
# Validate a generated JSON report via:
#   nickel export --eval '(import "report-contract.ncl").validate (import "out/scorecard-latest.json")'
let C = import "contract.ncl" in

let UnitRssSample = {
  unit | C.NonEmptyString,
  active_state | C.NonEmptyString,
  rss_mib | C.NullableNonNegativeNumber,
  within_budget | Bool,
}
in

let ControlPlaneRssAxis = {
  status | C.AxisStatus,
  budget_mib | C.NonNegativeNumber,
  max_observed_rss_mib | C.NullableNonNegativeNumber,
  units | Array UnitRssSample,
  detail | C.NonEmptyString,
}
in

let IdleRaftNoopsAxis = {
  status | C.AxisStatus,
  target_max | C.NonNegativeNumber,
  observed_idle_noops | C.NullableNonNegativeNumber,
  endpoint | C.NonEmptyString,
  detail | C.NonEmptyString,
}
in

let FleetDriftAxis = {
  status | C.AxisStatus,
  target_max_drifted | C.NonNegativeNumber,
  total_machines | C.NonNegativeNumber,
  drifted_count | C.NonNegativeNumber,
  drifted_machines | Array C.NonEmptyString,
  endpoint | C.NonEmptyString,
  detail | C.NonEmptyString,
}
in

let MantleCasHitRateAxis = {
  status | C.AxisStatus,
  target_min_pct | C.Percentage,
  observed_hit_rate_pct | C.NullablePercentage,
  endpoint_reachable | Bool,
  endpoint | C.NonEmptyString,
  detail | C.NonEmptyString,
}
in

let DataplaneTransportAxis = {
  status | C.AxisStatus,
  required_mode | C.DataplaneMode,
  observed_mode | C.DataplaneMode,
  iroh_units_active | Array C.NonEmptyString,
  tailscale_active | Bool,
  tailscale_bound_fleet_services | Array C.NonEmptyString,
  detail | C.NonEmptyString,
}
in

let ChaosControlGateAxis = {
  status | C.AxisStatus,
  contract_ref | C.NonEmptyString,
  receipt_path | C.NonEmptyString,
  receipt_present | Bool,
  receipt_status | C.NullableString,
  detail | C.NonEmptyString,
}
in

let AspenMoltenAxis = {
  status | C.AxisStatus,
  required_health | C.NonEmptyString,
  observed_health | C.NonEmptyString,
  active_units | Array C.NonEmptyString,
  detail | C.NonEmptyString,
}
in

let ScorecardSummary = {
  total_axes | C.NonNegativeNumber,
  pass_count | C.NonNegativeNumber,
  pending_migration_count | C.NonNegativeNumber,
  unavailable_count | C.NonNegativeNumber,
  fail_count | C.NonNegativeNumber,
}
in

let ScorecardReportContract = {
  schema_version
    | std.contract.from_predicate (fun s => s == "onix.fleet_vs_k8s.scorecard.v1"),
  cohort_id | C.NonEmptyString,
  generated_at_utc | C.NonEmptyString,
  probed_host | C.NonEmptyString,
  verdict | C.Verdict,
  summary | ScorecardSummary,
  axes = {
    control_plane_rss | ControlPlaneRssAxis,
    idle_raft_noops | IdleRaftNoopsAxis,
    fleet_drift | FleetDriftAxis,
    mantle_cas_peer_hit_rate | MantleCasHitRateAxis,
    dataplane_transport | DataplaneTransportAxis,
    chaoscontrol_cohort_gate | ChaosControlGateAxis,
    aspen_molten_replication | AspenMoltenAxis,
  },
  evidence_blake3 | C.Blake3Hex,
}
in

{
  ScorecardReport = ScorecardReportContract,
  validate = fun report => report | ScorecardReportContract,
}
