# Target physical fleet cohort and live probe topology for the 100x-vs-K8s scorecard.
let C = import "contract.ncl" in

let HostTarget = {
  name | C.NonEmptyString,
  role | C.NonEmptyString,
  cutover_wave | C.NonNegativeNumber,
  target_os | C.OsFamily,
  molten_voter | Bool,
}
in

let CohortSpec = {
  cohort_id | C.NonEmptyString,
  cairn_dag_root | C.NonEmptyString,
  cairn_dag_changes | Array C.NonEmptyString,
  upstream_contracts = {
    onix_modules_iroh | C.NonEmptyString,
    onix_modules_molten | C.NonEmptyString,
    chaoscontrol_cohort_profile | C.NonEmptyString,
    aspen_molten_gate | C.NonEmptyString,
  },
  lattice_workflows = {
    gen_verify | C.NonEmptyString,
    chaoscontrol_gate | C.NonEmptyString,
    fleet_rollout | C.NonEmptyString,
    hillclimb | C.NonEmptyString,
  },
  thresholds | C.Thresholds,
  control_plane_units | Array C.NonEmptyString,
  iroh_units | Array C.NonEmptyString,
  molten_units | Array C.NonEmptyString,
  endpoints = {
    kiln_fleet_base | C.NonEmptyString,
    mantle_cas_base | C.NonEmptyString,
    chaoscontrol_receipt_path | C.NonEmptyString,
  },
  hosts | Array HostTarget,
}
in

{
  cohort_id = "onix-fleet-100x-v1",
  cairn_dag_root = ".cairn/changes",
  cairn_dag_changes = [
    "unify-onixos-fleet-services",
    "cutover-fleet-to-iroh-transport",
    "gate-onixos-fleet-in-chaoscontrol",
    "cutover-physical-hosts-to-onixos",
    "autonomous-fleet-convergence-loop",
  ],
  upstream_contracts = {
    onix_modules_iroh = "onixcomputer/onix-modules:modules/iroh-fleet.ncl",
    onix_modules_molten = "onixcomputer/onix-modules:modules/molten-node.ncl",
    chaoscontrol_cohort_profile = "brittonr/chaoscontrol:contracts/onixos-fleet-cohort/profile.ncl",
    aspen_molten_gate = "brittonr/aspen:workflows/molten-chaoscontrol-gate.ncl",
  },
  lattice_workflows = {
    gen_verify = "workflows/fleet-k8s-100x/onixos-gen-verify.ncl",
    chaoscontrol_gate = "workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl",
    fleet_rollout = "workflows/fleet-k8s-100x/fleet-rollout.ncl",
    hillclimb = "workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl",
  },
  thresholds = C.default_thresholds,
  control_plane_units = [
    "kiln-fleet.service",
    "mantle-cas-http.service",
    "iroh-ssh.service",
    "herdr-iroh.service",
  ],
  iroh_units = [
    "iroh-ssh.service",
    "herdr-iroh.service",
  ],
  molten_units = [
    "cloud-hypervisor-molten-vm-bd1.service",
    "molten-node.service",
  ],
  endpoints = {
    kiln_fleet_base = "http://100.110.43.11:8095",
    mantle_cas_base = "http://100.110.43.11:7780",
    chaoscontrol_receipt_path = "evidence/chaoscontrol-cohort-report.json",
  },
  hosts = [
    {
      name = "aspen2",
      role = "onixos-baseline",
      cutover_wave = 0,
      target_os = "onixos",
      molten_voter = false,
    },
    {
      name = "aspen1",
      role = "compute-and-molten-voter",
      cutover_wave = 1,
      target_os = "onixos",
      molten_voter = true,
    },
    {
      name = "aspen3",
      role = "compute-npu-and-molten-voter",
      cutover_wave = 2,
      target_os = "onixos",
      molten_voter = true,
    },
    {
      name = "britton-desktop",
      role = "controller-and-molten-voter",
      cutover_wave = 3,
      target_os = "onixos",
      molten_voter = true,
    },
  ],
} | CohortSpec
