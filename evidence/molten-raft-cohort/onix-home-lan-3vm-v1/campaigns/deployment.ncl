# The deployed three-guest Molten Raft cohort `onix-home-lan-3vm-v1` at Aspen R6, as the
# `deployment` record Aspen's `config/live-reliability/cohort-campaign.ncl` takes. Every value is
# the deployed one (this repository's cohort configuration, guests read over root ssh on
# 2026-12-01); `export.sh` recomputes each digest from its store path and refuses a mismatch.
# The Aspen imports resolve through `nickel -I <the locked molten input's source>` (`export.sh`).
let mk_campaign = import "config/live-reliability/campaign.ncl" in
let binding = "/nix/store/h8388c8hi394zhbqial1dyyylnyp82ww-molten-node-source-binding-v2" in
# BLAKE3 of `${binding}/bin/molten`, which `binding.json` also names as `executable_ref`.
let executable = "blake3:3a2e18400de2ad7888288ff3430c4b9bcc4ac24f99112d4f84890938f32bfb79" in
# onix-core `inputs.molten-checker` (OnixOS 05fe8ac8) `semantic-history-contract`.
let checker_executable = "/nix/store/h1bfdpnhhz4cvr728qnc2mq1hfw5yxba-semantic-history-contract-0.1.0-ec8aa799/bin/semantic-history-contract" in
let checker_digest = "blake3:93189d4e2f9295ef4606b3307385956431c4ab317745538ffcdd58bb8fb0287e" in
# The identities onix-core `modules/molten-cohort/cohort.nix` measures for the signed workload.
let product_identities = {
  generator_ref = executable,
  adapter_ref = executable,
  model_ref = checker_digest,
  outcome_ref = "blake3:5d9a342c18f4de26ab58da68a2d44341478eb58c9e151e92e8a1e4db2473e874",
}
in
# Cohort order (`inventory/tags/molten-raft-cohort.json` `cohorts.production`).
let guests = [
  { name = "molten-vm-bd1", address = "172.16.0.21", physical = "britton-desktop", host_ssh = "root@192.168.1.252" },
  { name = "molten-vm-a1-1", address = "172.16.1.21", physical = "aspen1", host_ssh = "root@aspen1.local" },
  { name = "molten-vm-a3-1", address = "172.16.2.21", physical = "aspen3", host_ssh = "root@192.168.1.132" },
]
in
let public_endpoints = std.array.map (fun guest => "%{guest.address}:7500") guests in
let workloads = mk_campaign { identities = product_identities, endpoints = public_endpoints } in
let deployment = {
  # `r6`: runs against Aspen R6 (R5 plus a leader that refuses work once no quorum answers it, and
  # a catch-up heal deadline that covers the catch-up outage). The R2 to R5 runs are kept as a
  # record, not evidence (`runs-r2/NOTES.md` to `runs-r5/NOTES.md`).
  run_prefix = "r6-20261201",
  environment = "onix-home-lan-3vm-v1",
  aspen_rev = "249e20febb7ef4939056360160034898c62fc8e8",
  cohort_run_id = "molten-raft-cohort-onix-home-lan-3vm-v1",
  controller_address = "192.168.1.252",
  source_binding_ref = "blake3:21de9e4b8f6db75bc94a928304980903173f29d33e2d78444cc9f9643591c409",
  build_ref = binding,
  product_executable = executable,
  molten = "%{binding}/bin/molten",
  client_key = "/run/user/1555/molten-controller/client.key",
  peer_ports = [7400, 7600],
  hosts =
    std.array.map
      (fun guest =>
        {
          node = "node:%{guest.name}",
          ssh = "root@%{guest.address}",
          peer_address = guest.address,
          endpoint = "%{guest.address}:7500",
          unit = "molten-coordination.service",
          service_user = "molten",
          state_root = "/var/lib/molten",
          # Controller-side: `molten reliability live-authority --controller` writes
          # `<out>/<member>/` and `molten reliability provision` signs it into this root.
          authority_root = "/run/user/1555/molten-controller/authority/%{guest.name}",
          # Guest-side: the `molten-coordination-authority` unit's RuntimeDirectory.
          readiness_admission = "/run/molten-artifacts/molten-coordination-authority/readiness-admission.json",
          vm = {
            host = guest.physical,
            ssh = guest.host_ssh,
            unit = "cloud-hypervisor-%{guest.name}.service",
          },
        }
      )
      guests,
  checker_id = "semantic-history-contract",
  checker = {
    executable = checker_executable,
    executable_blake3 = checker_digest,
    checker_ref = checker_digest,
    # The checker's admitted maxima: the snapshot catch-up history (2.3 MB) takes about 30 s and
    # exceeds 20 s; 8 MiB is also the profile's `evidence.max_bytes`.
    timeout_ms = 120000,
    max_bytes = 8388608,
  },
  identities = {
    molten-build = source_binding_ref,
    # BLAKE3 of the deployed cohort document (`cohort_file`).
    deployment = "blake3:c806361646d9dca02463cf32488e1fe23aebbcdb3d523c27583ca34aaec0182d",
    # BLAKE3 of OnixOS 05fe8ac8 `modules/molten-node.ncl`.
    onixos-native-service = "blake3:ddc20104f24a3621718814eb1ae6f69d03bbe0d53e087c14dd06992956c08ea1",
    # BLAKE3 of the per-member coordination settings (`nix/live-reliability/campaign.nix` shape)
    # derived from the cohort document; `export.sh` shows the derivation.
    service-profile = "blake3:4e440b479332643dfa3fbe0254b8edd78e27429e179419d64aa91b52c5d4df1a",
    artifact = executable,
  },
  timing = { request_deadline_ms = 10000, probe_interval_ms = 250, reboot_return_ms = 600000 },
  cohort_file = "/nix/store/0gr06id33pbcvxn8bysl5vn6n72yl3az-molten-raft-cohort.json",
  keys_dir = "/run/molten-cohort/keys",
  member_name = "molten-vm-bd1",
  renew_unit = "molten-coordination-renew.service",
  # Rolls back only to a generation that runs this binding and the same cohort document, so the
  # rollback never downgrades a node or switches its workload. The authority unit names the cohort
  # document. A previous generation that runs another binding (bd1's R1 generations) or another
  # workload (the catch-up deployment, run `r5-20261201-operator-recovery`) restores the current
  # generation and fails the step. Before this campaign, a `deployLabel` bump in the onix-core
  # inventory gives the guests such a previous generation.
  rollback_script = "p=/nix/var/nix/profiles/system && g=$(readlink $p) && g=${g#system-} && g=${g%-link} && echo \"$g\" > /run/molten-campaign-forward-generation && nix-env -p $p --rollback && u=etc/systemd/system/molten-coordination-authority.service && if ! grep -q %{binding}/bin/molten $p/etc/systemd/system/molten-coordination.service; then nix-env -p $p --switch-generation \"$g\"; echo 'previous generation runs another binding' >&2; exit 1; elif [ \"$(cat $p/$u)\" != \"$(cat /nix/var/nix/profiles/system-$g-link/$u)\" ]; then nix-env -p $p --switch-generation \"$g\"; echo 'previous generation runs another cohort document' >&2; exit 1; else $p/bin/switch-to-configuration switch; fi",
  forward_script = "p=/nix/var/nix/profiles/system && nix-env -p $p --switch-generation \"$(cat /run/molten-campaign-forward-generation)\" && $p/bin/switch-to-configuration switch && rm -f /run/molten-campaign-forward-generation",
  redb_path = "/var/lib/molten/ledger/coordination/fabric-durability.redb",
  # The live recipe's coordination namespace quota (`max_namespace_bytes` = `quota_bytes`).
  redb_max_bytes = 67108864,
}
in
let author = import "config/live-reliability/cohort-campaign.ncl" in
# Every selection runs against the deployed signed workload, `campaign.ncl` `register`. The
# snapshot catch-up selection needs the `snapshot_catch_up` workload, which nodes admit only after
# the cohort is redeployed with `"workload": "snapshot_catch_up"` (onix-core inventory); that
# redeploy builds another cohort document, so the catch-up selection names it and its digest: the
# R6 cohort document with `"workload": "snapshot_catch_up"` (onix-core inventory).
let snapshot_cohort_file = "/nix/store/56jq293a20nrp2zvl24c5mhyr39v1f66-molten-raft-cohort.json" in
let snapshot_deployment_ref = "blake3:599ee2f098283f336b3f871de823c00f9874a00ee406be3bbd1924a6358c48c3" in
let deployed = author (deployment & { profile = workloads.register }) in
let catch_up =
  author (
    deployment
    & {
      profile = workloads.snapshot_catch_up,
      cohort_file | force = snapshot_cohort_file,
      identities = { deployment | force = snapshot_deployment_ref },
    }
  )
in
# The soak judges one unchanged coordination PID for its whole span (Aspen
# `src/reliability/campaign/soaking/soak.rs`), and the cohort's grant renewal at 00:00 and 12:00
# UTC restarts coordination, so the measured span is 11 h 30 min, started right after a renewal,
# not the 24 h `cohort-campaign.ncl` authors. The bounded-resources claim states this span.
let soak_span_ms = 41400000 in
let soaked = deployed.resource_soak & { scenario = { declared = { duration_ms | force = soak_span_ms } } } in
# The first R6 soak (`r6-20261201-resource-soak`) lost 5.5–6.1 s of sampling at 00:07:39Z on
# 2026-12-02: the controller, britton-desktop, stalled under other agents' build load (load average
# 28–43), and every guest's ssh log shows the same hole, against the 5 s bound. Its rerun declares a
# 30 s bound. A restart still fails it, because every sample compares MainPID and NRestarts with the
# first, and MemoryPeak records the largest memory use between samples. What the looser bound gives
# up is 5 s sampling continuity for tasks, open file descriptors and the redb size.
let soak_rerun_max_gap_ms = 30000 in
let soaked_rerun =
  soaked
  & {
    run_id | force = "%{deployment.run_prefix}-resource-soak-2",
    scenario = { declared = { max_gap_ms | force = soak_rerun_max_gap_ms } },
  }
in
# Aspen's runbook check (`src/reliability/campaign/faulting/verify.rs` `cohort`) reads every
# endpoint once as soon as the members agree on a term, and right after a restart the new leader
# can still answer `info` (run `r2p-20261130-operator-recovery`, 21:41Z). Each step therefore ends
# with an operator action, run on every member after the step's own actions, that waits until the
# member's signed coordination status reports ready (a quorum-current answer from the leader),
# bounded at 60 s. The transcript records it like every other action.
let wait_ready = "timeout 60 sh -c 'until sudo -u molten %{deployment.molten} reliability service status --state-root /var/lib/molten 2>/dev/null | grep -q ready.:true; do sleep 1; done'" in
let settled =
  std.array.map
    (fun step => std.record.update "actions" (step.actions @ [{ host = "all", script = wait_ready }]) step)
    deployed.operator_recovery.scenario.steps
in
# The replay runs from a reset that brings `molten-vm-bd1`, the replay's member, up first so that it
# leads when the write is captured (`LEADER_FIRST=1`).
let recovered = deployed.operator_recovery & { scenario = { steps | force = settled } } in
# The majority stop stops molten-vm-bd1 and molten-vm-a1-1. Its leader-survivor run starts from a
# reset that brings molten-vm-a3-1 up first (`LEADER_FIRST=3`), so that the surviving member leads
# when the majority stops: the case Aspen R6 `fail-fast-leader-without-quorum` fixes.
let leader_survivor =
  deployed.majority_stop & { run_id | force = "%{deployment.run_prefix}-majority-stop-leader-survivor" }
in
std.record.update "majority_stop_leader_survivor" leader_survivor (
  std.record.update "operator_recovery" recovered (
    std.record.update "resource_soak_2" soaked_rerun (
      std.record.update "resource_soak" soaked (std.record.update "snapshot_catch_up" catch_up.snapshot_catch_up deployed)
    )
  )
)
