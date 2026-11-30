# The deployed three-guest Molten Raft cohort `onix-home-lan-3vm-v1` at Aspen R2, as the
# `deployment` record Aspen's `config/live-reliability/cohort-campaign.ncl` takes. Every value is
# the deployed one (this repository's cohort configuration, guests read over root ssh on
# 2026-11-30); `export.sh` recomputes each digest from its store path and refuses a mismatch.
# The Aspen imports resolve through `nickel -I <the locked molten input's source>` (`export.sh`).
let mk_campaign = import "config/live-reliability/campaign.ncl" in
let binding = "/nix/store/yb2s719j9444dkj6789f3b5a28b6kav6-molten-node-source-binding-v2" in
# BLAKE3 of `${binding}/bin/molten`, which `binding.json` also names as `executable_ref`.
let executable = "blake3:e6444edb741dbdc303687efde1bf82610c0b2d30aa5ef07b3b113051b588c7a1" in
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
  # `r2p`: runs against the paced node loop (onix-core 18ea2404). The two earlier `r2-20261130`
  # no-fault runs predate it and are kept as notes, not evidence (`runs/NOTES.md`).
  run_prefix = "r2p-20261130",
  environment = "onix-home-lan-3vm-v1",
  aspen_rev = "1b4234753d8a2f02744b715bef7e1399ecfee7aa",
  cohort_run_id = "molten-raft-cohort-onix-home-lan-3vm-v1",
  controller_address = "192.168.1.252",
  source_binding_ref = "blake3:7b6c85bbb5ad32ff5c0d95ad28cdfde8fdd8bdc0ad5ea3ee8671a6411c2dcdfe",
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
    deployment = "blake3:47889f3981f7bcb898ad58587a9e92b668f5fb6c6e1aa46be3ee9ec14f3820f1",
    # BLAKE3 of OnixOS 05fe8ac8 `modules/molten-node.ncl`.
    onixos-native-service = "blake3:ddc20104f24a3621718814eb1ae6f69d03bbe0d53e087c14dd06992956c08ea1",
    # BLAKE3 of the per-member coordination settings (`nix/live-reliability/campaign.nix` shape)
    # derived from the cohort document; `export.sh` shows the derivation.
    service-profile = "blake3:4e440b479332643dfa3fbe0254b8edd78e27429e179419d64aa91b52c5d4df1a",
    artifact = executable,
  },
  timing = { request_deadline_ms = 10000, probe_interval_ms = 250, reboot_return_ms = 600000 },
  cohort_file = "/nix/store/b1yylk3ynwri7n3sw0vasm9sjisd8j8p-molten-raft-cohort.json",
  keys_dir = "/run/molten-cohort/keys",
  member_name = "molten-vm-bd1",
  renew_unit = "molten-coordination-renew.service",
  # Rolls back only to a generation that runs this binding: bd1's earlier generations run R1, so
  # there the step restores the current generation and fails instead of downgrading the node.
  rollback_script = "p=/nix/var/nix/profiles/system && g=$(readlink $p) && g=${g#system-} && g=${g%-link} && echo \"$g\" > /run/molten-campaign-forward-generation && nix-env -p $p --rollback && if grep -q %{binding}/bin/molten $p/etc/systemd/system/molten-coordination.service; then $p/bin/switch-to-configuration switch; else nix-env -p $p --switch-generation \"$g\"; echo 'previous generation runs another binding' >&2; exit 1; fi",
  forward_script = "p=/nix/var/nix/profiles/system && nix-env -p $p --switch-generation \"$(cat /run/molten-campaign-forward-generation)\" && $p/bin/switch-to-configuration switch && rm -f /run/molten-campaign-forward-generation",
  redb_path = "/var/lib/molten/ledger/coordination/fabric-durability.redb",
  # The live recipe's coordination namespace quota (`max_namespace_bytes` = `quota_bytes`).
  redb_max_bytes = 67108864,
}
in
let author = import "config/live-reliability/cohort-campaign.ncl" in
# Every selection runs against the deployed signed workload, `campaign.ncl` `register`. The
# snapshot catch-up selection needs the `snapshot_catch_up` workload, which nodes admit only after
# the cohort is redeployed with `"workload": "snapshot_catch_up"`; that redeploy changes
# `cohort_file` and `identities.deployment`, so re-export it with those values before its live run.
let deployed = author (deployment & { profile = workloads.register }) in
let catch_up = author (deployment & { profile = workloads.snapshot_catch_up }) in
# The soak judges one unchanged coordination PID for its whole span (Aspen
# `src/reliability/campaign/soaking/soak.rs`), and the cohort's grant renewal at 00:00 and 12:00
# UTC restarts coordination, so the measured span is 11 h 30 min, started right after a renewal,
# not the 24 h `cohort-campaign.ncl` authors. The bounded-resources claim states this span.
let soak_span_ms = 41400000 in
let soaked = deployed.resource_soak & { scenario = { declared = { duration_ms | force = soak_span_ms } } } in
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
# Reruns take a new run id: a bundle needs distinct run ids, and the first attempts stay on record
# (`runs/NOTES.md`). The replay rerun starts from a reset that brings `molten-vm-bd1`, the replay's
# member, up first so that it leads when the write is captured.
let recovered =
  deployed.operator_recovery
  & { run_id | force = "%{deployment.run_prefix}-operator-recovery-2", scenario = { steps | force = settled } }
in
let replayed = deployed.stale_epoch_replay & { run_id | force = "%{deployment.run_prefix}-stale-epoch-replay-2" } in
std.record.update "operator_recovery" recovered (
  std.record.update "stale_epoch_replay" replayed (
    std.record.update "resource_soak" soaked (std.record.update "snapshot_catch_up" catch_up.snapshot_catch_up deployed)
  )
)
