# Typed Nickel contracts for the 100x-Better-Than-K8s Fleet Invariant Scorecard.
#
# Shared by `cohort.ncl`, `report-contract.ncl`, and Lattice workflows under
# `workflows/fleet-k8s-100x/`.
let is_hex_64 = fun s =>
  std.is_string s
  && std.string.length s == 64
  && std.string.is_match "^[0-9a-f]{64}$" s
in

let is_non_empty_string = fun s =>
  std.is_string s && std.string.length s > 0
in

let is_non_negative_number = fun n =>
  std.is_number n && n >= 0
in

let is_percentage = fun n =>
  std.is_number n && n >= 0 && n <= 100
in

let is_axis_status = fun s =>
  std.array.elem s ["pass", "fail", "pending_migration", "unavailable"]
in

let is_verdict = fun s =>
  std.array.elem s ["PASS", "PENDING_MIGRATION", "FAIL"]
in

let is_dataplane_mode = fun s =>
  std.array.elem s ["tailscale_primary", "dual_stack", "iroh_primary", "unknown"]
in

let is_os_family = fun s =>
  std.array.elem s ["onixos", "nixos_legacy", "unknown"]
in

{
  NonEmptyString = std.contract.from_predicate is_non_empty_string,
  NonNegativeNumber = std.contract.from_predicate is_non_negative_number,
  Percentage = std.contract.from_predicate is_percentage,
  Blake3Hex = std.contract.from_predicate is_hex_64,
  AxisStatus = std.contract.from_predicate is_axis_status,
  Verdict = std.contract.from_predicate is_verdict,
  DataplaneMode = std.contract.from_predicate is_dataplane_mode,
  OsFamily = std.contract.from_predicate is_os_family,

  NullableNonNegativeNumber =
    std.contract.from_predicate (fun v => v == null || is_non_negative_number v),

  NullablePercentage =
    std.contract.from_predicate (fun v => v == null || is_percentage v),

  NullableString =
    std.contract.from_predicate (fun v => v == null || std.is_string v),

  Thresholds = {
    max_control_plane_rss_mib | NonNegativeNumber,
    max_idle_raft_noops | NonNegativeNumber,
    max_drifted_hosts | NonNegativeNumber,
    min_cas_peer_hit_rate_pct | Percentage,
    required_dataplane | DataplaneMode,
    required_chaoscontrol_gate | AxisStatus,
    required_molten_health | NonEmptyString,
    max_esp_mib | NonNegativeNumber,
  },

  default_thresholds | Thresholds = {
    max_control_plane_rss_mib = 100,
    max_idle_raft_noops = 0,
    max_drifted_hosts = 0,
    min_cas_peer_hit_rate_pct = 90,
    required_dataplane = "iroh_primary",
    required_chaoscontrol_gate = "pass",
    required_molten_health = "healthy",
    max_esp_mib = 150,
  },
}
