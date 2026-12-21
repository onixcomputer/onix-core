# Declarative Aspen Raft DurableScheduleV1 catalog.
#
# Migrates all 27 host-local systemd timers across the 5-node Onix fleet
# (britton-desktop, aspen1, aspen2, aspen3, britton-mac-pro) into replicated
# Aspen Raft durable schedules with explicit lease TTLs, node eligibility,
# catch-up semantics, and least-privilege capability scopes.
#
# Validation:
#   nickel typecheck inventory/tags/aspen-schedules.ncl
#   nickel export --format json inventory/tags/aspen-schedules.ncl
let machines_data = import "../core/machines.ncl" in
let known_machines = std.record.fields machines_data.machines in

let Exact = fun expected =>
  std.contract.from_validator (match {
    value if std.is_string value && value == expected => 'Ok,
    _ => 'Error { message = "expected exact string \"%{expected}\"" },
  })
in

let ScheduleId =
  std.contract.from_validator (match {
    value if std.is_string value
      && std.string.is_match "^[a-z0-9]([a-z0-9-]*[a-z0-9])?$" value
      && std.string.length value <= 64 => 'Ok,
    value if std.is_string value =>
      'Error {
        message = "invalid schedule_id \"%{value}\"",
        notes = ["Must be lowercase kebab-case, 1-64 chars"],
      },
    _ => 'Error { message = "schedule_id must be a string" },
  })
in

let PositiveInt =
  std.contract.from_validator (match {
    value if std.is_number value && value > 0 && value % 1 == 0 => 'Ok,
    _ => 'Error { message = "must be a positive integer" },
  })
in

let LeaseTtlSeconds =
  std.contract.from_validator (match {
    value if std.is_number value && value >= 5 && value <= 86400 && value % 1 == 0 => 'Ok,
    _ => 'Error { message = "lease_ttl_seconds must be an integer in [5, 86400]" },
  })
in

let FleetNode =
  std.contract.from_validator (match {
    value if std.is_string value && std.array.elem value known_machines => 'Ok,
    value if std.is_string value =>
      'Error {
        message = "unknown fleet node \"%{value}\"",
        notes = ["Must exist in inventory/core/machines.ncl"],
      },
    _ => 'Error { message = "fleet node must be a string" },
  })
in

let NonEmptyNodes =
  std.contract.Sequence [
    Array FleetNode,
    std.contract.from_validator (fun nodes =>
      if std.array.length nodes == 0 then
        'Error { message = "eligible_nodes must be non-empty" }
      else
        'Ok
    ),
  ]
in

let CatchUpPolicy =
  std.contract.from_validator (match {
    value if std.is_string value
      && std.array.elem value ["skip", "coalesce_single", "replay_bounded"] => 'Ok,
    value if std.is_string value =>
      'Error {
        message = "invalid catch_up_policy \"%{value}\"",
        notes = ["Valid: skip, coalesce_single, replay_bounded"],
      },
    _ => 'Error { message = "catch_up_policy must be a string" },
  })
in

let CapabilityScope =
  std.contract.from_validator (match {
    value if std.is_string value
      && std.string.is_match "^aspen\\.cap://[a-z0-9-]+(/[a-z0-9._-]+)+$" value => 'Ok,
    value if std.is_string value =>
      'Error {
        message = "invalid capability_scope \"%{value}\"",
        notes = ["Must match aspen.cap://<domain>/<action-path>"],
      },
    _ => 'Error { message = "capability_scope must be a string" },
  })
in

let CronExpr =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value >= 9 => 'Ok,
    _ => 'Error { message = "cron must be a non-empty 5-field cron expression" },
  })
in

let TriggerValid =
  std.contract.from_validator (fun sched =>
    let has_interval = std.record.has_field "interval_seconds" sched in
    let has_cron = std.record.has_field "cron" sched in
    if has_interval && has_cron then
      'Error { message = "%{sched.schedule_id}: specify either interval_seconds or cron, not both" }
    else if !has_interval && !has_cron then
      'Error { message = "%{sched.schedule_id}: must specify either interval_seconds or cron" }
    else
      'Ok
  )
in

let DurableScheduleV1 =
  std.contract.Sequence [
    {
      schedule_id | ScheduleId,
      legacy_unit | String,
      description | String,
      interval_seconds | PositiveInt | optional,
      cron | CronExpr | optional,
      lease_ttl_seconds | LeaseTtlSeconds,
      eligible_nodes | NonEmptyNodes,
      catch_up_policy | CatchUpPolicy,
      capability_scope | CapabilityScope,
    },
    TriggerValid,
  ]
in

let UniqueScheduleIds =
  std.contract.from_validator (fun schedules =>
    let ids = std.array.map (fun s => s.schedule_id) schedules in
    let sorted = std.array.sort std.string.compare ids in
    let has_dup =
      std.array.fold_left
        (fun acc id =>
          if acc.dup then
            acc
          else if acc.prev == id then
            { prev = id, dup = true, offending = id }
          else
            { prev = id, dup = false, offending = "" }
        )
        { prev = "", dup = false, offending = "" }
        sorted
    in
    if has_dup.dup then
      'Error { message = "duplicate schedule_id \"%{has_dup.offending}\"" }
    else
      'Ok
  )
in

let DurableScheduleCatalogV1 = {
  schema | Exact "aspen.durable-schedule-catalog.v1",
  version | Exact "DurableScheduleV1",
  quorum_voters | NonEmptyNodes,
  schedules | Array DurableScheduleV1 | UniqueScheduleIds,
}
in

let voters = ["britton-desktop", "aspen1", "aspen2"] in
let x86_fleet = ["britton-desktop", "aspen1", "aspen2", "aspen3"] in
let all_fleet = ["britton-desktop", "aspen1", "aspen2", "aspen3", "britton-mac-pro"] in

{
  schema = "aspen.durable-schedule-catalog.v1",
  version = "DurableScheduleV1",
  quorum_voters = voters,
  schedules = [
    # --- 1-6: Kiln Fleet control-plane & disk hygiene ---
    {
      schedule_id = "kiln-fleet-cairn-intake",
      legacy_unit = "kiln-fleet-cairn-intake.timer",
      description = "Poll enrolled Cairn change trees and project ready work items into the Kiln ledger.",
      interval_seconds = 300,
      lease_ttl_seconds = 240,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://kiln/cairn-intake/project",
    },
    {
      schedule_id = "kiln-fleet-github-poll",
      legacy_unit = "kiln-fleet-github-poll.timer",
      description = "Poll GitHub issues and PR states for enrolled OnixResearch repositories.",
      interval_seconds = 300,
      lease_ttl_seconds = 240,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://kiln/github-poll/sync",
    },
    {
      schedule_id = "kiln-fleet-spec-sync",
      legacy_unit = "kiln-fleet-spec-sync.timer",
      description = "Sync desired fleet generation specs from origin/main into Kiln drift state.",
      interval_seconds = 300,
      lease_ttl_seconds = 180,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://kiln/fleet-spec/sync",
    },
    {
      schedule_id = "kiln-fleet-status-reporter",
      legacy_unit = "kiln-fleet-status-reporter.timer",
      description = "Emit host generation, system path, and required unit health heartbeats to Kiln.",
      interval_seconds = 60,
      lease_ttl_seconds = 45,
      eligible_nodes = all_fleet,
      catch_up_policy = "skip",
      capability_scope = "aspen.cap://kiln/status/report",
    },
    {
      schedule_id = "kiln-disk-gc",
      legacy_unit = "kiln-disk-gc.timer",
      description = "Prune stale /tmp scratch Cargo targets and unclaimed git worktrees under free-space pressure.",
      interval_seconds = 3600,
      lease_ttl_seconds = 1800,
      eligible_nodes = x86_fleet,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://host/disk-gc/apply",
    },
    {
      schedule_id = "kiln-factory-reconcile",
      legacy_unit = "kiln-factory-reconcile.timer",
      description = "Hourly Kiln software factory bundle and pipeline reconciliation sweep.",
      interval_seconds = 3600,
      lease_ttl_seconds = 1200,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://kiln/factory/reconcile",
    },

    # --- 7-9: Swarm News publication, DNS & archive ---
    {
      schedule_id = "swarm-news-site",
      legacy_unit = "swarm-news-site.timer",
      description = "Render static swarm.blr.dev archive snapshot from the private renews-iroh server.",
      cron = "*/15 * * * *",
      lease_ttl_seconds = 300,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://swarm-news/site/render",
    },
    {
      schedule_id = "swarm-news-dns",
      legacy_unit = "swarm-news-dns.timer",
      description = "Verify and publish _iroh-news.swarm.blr.dev TXT ticket and A record to Cloudflare.",
      interval_seconds = 3600,
      lease_ttl_seconds = 300,
      eligible_nodes = ["aspen1", "britton-desktop", "aspen2"],
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://swarm-news/dns/publish",
    },
    {
      schedule_id = "swarm-news-backup",
      legacy_unit = "swarm-news-backup.timer",
      description = "Daily durable archive snapshot of the swarm-news SQLite/NNTP spool.",
      cron = "0 3 * * *",
      lease_ttl_seconds = 1800,
      eligible_nodes = ["aspen1", "britton-desktop", "aspen2"],
      catch_up_policy = "replay_bounded",
      capability_scope = "aspen.cap://swarm-news/backup/snapshot",
    },

    # --- 10-11: Speculative co-execution & deploy closure prewarming ---
    {
      schedule_id = "speculative-coexec",
      legacy_unit = "speculative-coexec.timer",
      description = "Periodic fix-before-you-look speculative verification probe in isolated worktrees.",
      interval_seconds = 300,
      lease_ttl_seconds = 240,
      eligible_nodes = voters,
      catch_up_policy = "skip",
      capability_scope = "aspen.cap://kiln/speculative/coexec",
    },
    {
      schedule_id = "speculative-prewarm",
      legacy_unit = "speculative-prewarm.timer",
      description = "Prewarm deploy closures and Mantle rust-cache entries for upcoming fleet rollouts.",
      interval_seconds = 1800,
      lease_ttl_seconds = 1200,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://mantle/closure/prewarm",
    },

    # --- 12-14: Host storage & ZFS pressure hygiene ---
    {
      schedule_id = "cargo-target-prune",
      legacy_unit = "cargo-target-prune.timer",
      description = "Six-hourly pressure-aware cleanup of stale dated Cargo target directories.",
      cron = "0 */6 * * *",
      lease_ttl_seconds = 900,
      eligible_nodes = x86_fleet,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://host/cargo-target/prune",
    },
    {
      schedule_id = "aspen3-disk-pressure-guard",
      legacy_unit = "aspen3-disk-pressure-guard.timer",
      description = "Hourly ZFS reservation rebalance and disk pressure guard on aspen3.",
      interval_seconds = 3600,
      lease_ttl_seconds = 600,
      eligible_nodes = ["aspen3"],
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://host/zfs-guard/rebalance",
    },
    {
      schedule_id = "aspen3-storage-cleanup",
      legacy_unit = "aspen3-storage-cleanup.timer",
      description = "Daily NixOS generation, staging, and scratch GC root cleanup on aspen3.",
      cron = "0 4 * * *",
      lease_ttl_seconds = 1800,
      eligible_nodes = ["aspen3"],
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://host/storage/cleanup",
    },

    # --- 15-17: Off-host & encrypted fleet backups ---
    {
      schedule_id = "gdrive-backup",
      legacy_unit = "gdrive-backup-primary.timer",
      description = "Daily encrypted Restic backup of authoritative fleet state to Google Drive vault.",
      cron = "0 2 * * *",
      lease_ttl_seconds = 7200,
      eligible_nodes = voters,
      catch_up_policy = "replay_bounded",
      capability_scope = "aspen.cap://backup/gdrive/run",
    },
    {
      schedule_id = "borgbackup-fleet",
      legacy_unit = "borgbackup-job-aspen1.timer",
      description = "Daily BorgBackup replication from fleet workstations and servers to aspen1 storage.",
      cron = "0 1 * * *",
      lease_ttl_seconds = 7200,
      eligible_nodes = x86_fleet,
      catch_up_policy = "replay_bounded",
      capability_scope = "aspen.cap://backup/borg/fleet",
    },
    {
      schedule_id = "borgbackup-radicle-forge",
      legacy_unit = "borgbackup-job-radicle-forge-backup.timer",
      description = "Daily BorgBackup of Radicle forge canonical git/COB state from aspen1 to aspen2.",
      cron = "30 2 * * *",
      lease_ttl_seconds = 3600,
      eligible_nodes = ["aspen1", "britton-desktop"],
      catch_up_policy = "replay_bounded",
      capability_scope = "aspen.cap://backup/borg/radicle-forge",
    },

    # --- 18-19: Radicle forge policy & CI ---
    {
      schedule_id = "radicle-policy-sync",
      legacy_unit = "radicle-node-policy-sync.timer",
      description = "Periodic Radicle node seed/follow policy reconciliation across fleet replicas.",
      interval_seconds = 300,
      lease_ttl_seconds = 180,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://radicle/policy/sync",
    },
    {
      schedule_id = "radicle-ci-sync",
      legacy_unit = "radicle-ci-runner-scan.timer",
      description = "Periodic Radicle CI patch and ref scan triggering deterministic verification runs.",
      interval_seconds = 300,
      lease_ttl_seconds = 240,
      eligible_nodes = ["aspen1", "britton-desktop", "aspen2"],
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://radicle/ci/scan",
    },

    # --- 20-21: Niks3 binary cache metadata & queue telemetry ---
    {
      schedule_id = "niks3-metadata-backup",
      legacy_unit = "niks3-metadata-backup.timer",
      description = "Daily Niks3 binary cache SQLite/Postgres metadata backup snapshot.",
      cron = "15 3 * * *",
      lease_ttl_seconds = 1800,
      eligible_nodes = voters,
      catch_up_policy = "replay_bounded",
      capability_scope = "aspen.cap://niks3/metadata/backup",
    },
    {
      schedule_id = "niks3-queue-metrics",
      legacy_unit = "niks3-queue-metrics.timer",
      description = "Emit Niks3 upload queue depth and cache hit-rate metrics to Prometheus textfile collector.",
      interval_seconds = 60,
      lease_ttl_seconds = 45,
      eligible_nodes = voters,
      catch_up_policy = "skip",
      capability_scope = "aspen.cap://niks3/metrics/export",
    },

    # --- 22: Mesh-LLM inference watchdog ---
    {
      schedule_id = "mesh-llm-watchdog",
      legacy_unit = "mesh-llm-watchdog.timer",
      description = "Health probe and peer liveness watchdog for private mesh-llm inference cluster.",
      interval_seconds = 60,
      lease_ttl_seconds = 45,
      eligible_nodes = x86_fleet,
      catch_up_policy = "skip",
      capability_scope = "aspen.cap://mesh-llm/watchdog/probe",
    },

    # --- 23-24: RustFS & Kache object storage maintenance ---
    {
      schedule_id = "rustfs-authority-backup",
      legacy_unit = "rustfs-authority-backup-rustfs-cluster.timer",
      description = "Daily authoritative RustFS bucket backup and integrity verification.",
      cron = "45 3 * * *",
      lease_ttl_seconds = 3600,
      eligible_nodes = voters,
      catch_up_policy = "replay_bounded",
      capability_scope = "aspen.cap://rustfs/authority/backup",
    },
    {
      schedule_id = "kache-rustfs-gc",
      legacy_unit = "kache-rustfs-gc.timer",
      description = "Daily garbage collection of local Kache CAS entries to prevent dataset ENOSPC.",
      cron = "30 4 * * *",
      lease_ttl_seconds = 1800,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://kache/store/gc",
    },

    # --- 25: Molten Raft coordination grant renewal ---
    {
      schedule_id = "molten-coordination-renew",
      legacy_unit = "molten-coordination-renew.timer",
      description = "Twice-daily bounded 24h coordination grant renewal across Molten Raft voters.",
      cron = "0 0,12 * * *",
      lease_ttl_seconds = 600,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://molten/coordination/renew-grant",
    },

    # --- 26: Tailscale/DNS endpoint reconciliation ---
    {
      schedule_id = "tailscale-dns-sync",
      legacy_unit = "tailscale-host-sync.timer",
      description = "Reconcile private/public DNS records and Tailscale peer host entries.",
      interval_seconds = 300,
      lease_ttl_seconds = 180,
      eligible_nodes = voters,
      catch_up_policy = "coalesce_single",
      capability_scope = "aspen.cap://network/dns-sync/reconcile",
    },

    # --- 27: SearXNG & fleet service health check ---
    {
      schedule_id = "searxng-health-check",
      legacy_unit = "searxng-health.timer",
      description = "Daily synthetic search and upstream engine health probe for SearXNG.",
      cron = "0 5 * * *",
      lease_ttl_seconds = 300,
      eligible_nodes = ["aspen1", "aspen2", "britton-desktop"],
      catch_up_policy = "skip",
      capability_scope = "aspen.cap://services/searxng/health-check",
    },
  ],
} | DurableScheduleCatalogV1
