# Service inventory — source of truth for data-only service instances.
#
# Defines service instances, their module bindings, role targets
# (tags and machines), and settings.
# Validated by Nickel contracts at export time.
#
# Services needing Nix paths (extraModules) have their data here
# and a thin .nix stub that adds the path. The loader merges them.
#
# Workflow:
#   1. Edit this file
#   2. Run: ncl export inventory/services/services.ncl
#   3. Contracts check module names, tags, machine refs — typos fail immediately
#   4. Commit .ncl
#
let { Services, ValidateRefs, ValidateSettings, .. } = import "contracts.ncl" in
let prom_rules = import "prometheus-rules.ncl" in
let ornith_9b_q8 = {
  checkpoint = "deepreinforce-ai/Ornith-1.0-9B-GGUF:Q8_0",
  recipe = "llamacpp",
  size = 9.53,
}
in
let ornith_35b_q4 = {
  checkpoint = "deepreinforce-ai/Ornith-1.0-35B-GGUF:Q4_K_M",
  recipe = "llamacpp",
  size = 21.17,
}
in
let ornith_35b_q8 = {
  checkpoint = "deepreinforce-ai/Ornith-1.0-35B-GGUF:Q8_0",
  recipe = "llamacpp",
  size = 36.9,
}
in
let ornith_35b_bf16 = {
  checkpoint = "deepreinforce-ai/Ornith-1.0-35B-GGUF:BF16",
  recipe = "llamacpp",
  size = 69.38,
}
in
let ornith_9b_q8_model = "user.Ornith-1.0-9B-Q8_0" in
let ornith_35b_q4_model = "user.Ornith-1.0-35B-Q4_K_M" in
let ornith_35b_q8_model = "user.Ornith-1.0-35B-Q8_0" in
let ornith_35b_bf16_model = "user.Ornith-1.0-35B-BF16" in
let radicle_node_address = "100.100.103.95" in
let radicle_desktop_replica_address = "100.110.43.11" in
let radicle_aspen3_replica_address = "100.108.13.4" in
let qwen_flash_backend_port = 13305 in
let qwen_flash_context_size = 32768 in
let qwen_flash_settings = {
  backend = "rocm-qwen4exp",
  host = "127.0.0.1",
  port = qwen_flash_backend_port,
  modelRepo = "orcarouter/Qwen3.8-Flash-Next-Uncensored-GGUF",
  modelRevision = "d2e41a316ee631cf17f83c8827800c836d30cbe6",
  modelFile = "Qwen3.8-Flash-Next-Uncensored-IQ4_XS-00001-of-00003.gguf",
  modelSha256 = "50dc0856abd4a8ecea97a47ffa197bde3ea8d7d0f49d0e1fea7f71c97e8a70d1",
  extraModelFiles = [
    "Qwen3.8-Flash-Next-Uncensored-IQ4_XS-00002-of-00003.gguf",
    "Qwen3.8-Flash-Next-Uncensored-IQ4_XS-00003-of-00003.gguf",
  ],
  extraModelSha256 = [
    "2a309e0b112fde96ba3bcba5a6b58cc05e5df7bb7fad5a990eaa51df335b0e43",
    "ebc43c58e2eaeba1d5bdf62c8cb1f0eac198c4dc01941f771921edeebf574bc3",
  ],
  multimodalProjectorFile = "mmproj-Qwen3.8-Flash-Next-Uncensored-F16.gguf",
  multimodalProjectorSha256 = "f0f352a97a62a057f3aecdb597cac664762cea2ca23f7b16ec92eee28c5572d9",
  huggingFaceTokenRequired = true,
  modelAlias = "Qwen3.8-Flash-Next-Uncensored",
  contextSize = qwen_flash_context_size,
  parallelSlots = 1,
  cacheTypeK = "q8_0",
  cacheTypeV = "q8_0",
  flashAttention = true,
  gpuPerformanceLock = true,
  noMmap = false,
  extraArgs = [
    "--fit",
    "off",
    "--jinja",
    "--no-ui",
  ],
}
in
let mesh_openai_endpoint_url = "http://127.0.0.1:%{qwen_flash_backend_port}/v1" in
let mesh_desktop_openai_endpoint_url = "http://127.0.0.1:8000/v1" in
let mesh_aspen1_openai_endpoint_url = "http://127.0.0.1:8000/v1" in
let mesh_aspen1_address = radicle_node_address in
let mesh_aspen2_address = "100.82.25.30" in
let mesh_aspen3_address = radicle_aspen3_replica_address in
let mesh_desktop_address = radicle_desktop_replica_address in
let underclass_mesh_gateway_port = 18081 in
let radicle_node_port = 8776 in
let radicle_replica_state_quota_gib = 64 in
let radicle_desktop_replica_node_fingerprint = "SHA256:JHQTPqoMr4kLqBsrAPSRNXUuzETiHAoiKBM/VWftmEg" in
let radicle_aspen3_replica_node_fingerprint = "SHA256:TEuGqHuV/3kGZzGiqUGCkCYG8ITfhV3TvJUjddv8fb0" in
let radicle_http_port = 8080 in
let radicle_https_origin_port = 8081 in
let radicle_aspen3_replica_node_id = "z6MkoHdimfedLwXjNZhxfAadc8H3rW2TMjpn7ATMNcRWieWh" in
let radicle_pilot_rid = "rad:z2CpqLFpdP36fZXYUK5ZNWxMibpCo" in
# Bounded Exec successor identity: one delegate, threshold 1, admitted under
# the OnixOS `bounded-exec-successor-single-delegate-bootstrap` profile pending
# a three-delegate identity. The pilot RID above stays served read-only.
let bounded_exec_rid = "rad:zG25DRmacxYQcXzZmLKj8tmgYbEG" in
let artifact_auth_rid = "rad:z4JGYYW7WsesXUq7MXVdx16Fawu2f" in
let execution_graph_rid = "rad:z2oYsb9jGTyp68BKYhzpivY1eK58a" in
let choregraph_rid = "rad:zL2ncTUeASVYwcoGkEXv9JKgGbAF" in
let durable_file_publication_rid = "rad:z3tAR4For7qw8ZirkJzoDw1VNDDLM" in
let koiterminal_rid = "rad:z2JQ8ihZZ6wraULQPzFWMh25B29rZ" in
let artifact_rid = "rad:z25ySMy8Hh3HpsxP5zcYoYgaMBi99" in
let radicle_private_pilot_rid = "rad:z3t9ykR1HfG9UkyKoQQg5ikkzrTxg" in
let radicle_seaglass_rid = "rad:z3xXXCQXCTquvAawh41YYs8yC8xmk" in
let kiln_aspen_canary_host_uid = 970 in
let kiln_aspen_canary_lattice_uid = 971 in
let kiln_aspen_canary_maximum_requests = 64 in
let kiln_aspen_canary_timeout_milliseconds = 30000 in
let kiln_aspen_ci_host_uid = 974 in
let kiln_aspen_ci_lattice_uid = 975 in
let kiln_aspen_ci_maximum_requests = 64 in
let kiln_aspen_ci_request_timeout_milliseconds = 30000 in
let kiln_aspen_ci_provider_timeout_milliseconds = 7200000 in
let kiln_aspen_ci_bytes_per_mebibyte = 1048576 in
let kiln_aspen_ci_output_max_mebibytes = 8 in
let kiln_aspen_ci_report_max_mebibytes = 17 in
let kiln_aspen_ci_output_max_bytes = kiln_aspen_ci_output_max_mebibytes * kiln_aspen_ci_bytes_per_mebibyte in
let kiln_aspen_ci_report_max_bytes = kiln_aspen_ci_report_max_mebibytes * kiln_aspen_ci_bytes_per_mebibyte in
let kiln_aspen_ci_wrapper_max_bytes = 262144 in
let kiln_aspen_ci_provider_poll_milliseconds = 100 in
let kiln_aspen_ci_teardown_timeout_milliseconds = 30000 in
let kiln_aspen_ci_stage_collision_attempts = 8 in
let radicle_hardened_wasmtime_rid = "rad:z3hRCegTsS8jpJVgxYfb9psEzxHpG" in
let radicle_vm_cohort_rid = "rad:z2QJLUqyAZnnHPiZQ1BFjLsX9ush3" in
let radicle_source_rids = [
  radicle_pilot_rid,
  artifact_auth_rid,
  execution_graph_rid,
  choregraph_rid,
  durable_file_publication_rid,
  koiterminal_rid,
  artifact_rid,
  bounded_exec_rid,
]
in
let radicle_private_source_rids = [
  radicle_private_pilot_rid,
  radicle_seaglass_rid,
  radicle_hardened_wasmtime_rid,
  radicle_vm_cohort_rid,
]
in
let radicle_production_seed_node_id = "z6MkfpHAyrqSqhpiSGayy6AjB6L5UWkKLvsZvLh5hYD7XSu8" in
let radicle_reviewed_commit = "9e64b2f429c8f9035a06fe60ace3adbf331c5598" in
let radicle_ci_policy_blake3 = "ab4e2ae72b22c4c2704aca88852e4e5f036c2ca7501d257d11bec8827af2ebb3" in
let radicle_ci_bot_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHwhn4nbFZOQxnyj+fRvABe+jU9IOVWY/bPx1PxA3utr" in
let radicle_ci_bot_node_id = "z6MknopLULJensBT5KGkC8h9KaHTNY5muZ9UffqroErX7Rni" in
let radicle_ci_bot_fingerprint = "SHA256:U4XxEymH9bpdWtN3Yl7ugkOn+Io1OrQ6H2UjkZC9Rg0" in
let radicle_delegates = [
  "did:key:z6MksnXbFoE8zkCkGWhHc8zuxpnEUhrJHv2KECRV4GSv9gkx",
]
in
let radicle_ci_scan_schedule = "*-*-* *:00/15:00" in
let radicle_backup_target_host = "britton-desktop" in
let radicle_backup_target_address = "100.110.43.11" in
let radicle_backup_target_failure_domain = "britton-desktop-workstation" in
let radicle_backup_repository_path = "/var/lib/radicle-backup" in
let radicle_backup_dataset = "datapool/radicle-backup" in
let radicle_backup_dataset_quota_gib = 256 in
let radicle_backup_retention_daily = 7 in
let radicle_backup_retention_weekly = 4 in
let radicle_backup_schedule = "Sun *-*-* 03:15:00" in
let bookshelf_address = "100.110.43.11" in
let bookshelf_port = 39300 in
let bookshelf_restart_delay_seconds = 5 in
let bookshelf_source_dir = "/datapool/bookshelf/source" in
let bookshelf_library_dir = "/datapool/bookshelf/library" in
let bookshelf_intake_port = 39301 in
let bookshelf_intake_max_megabytes = 256 in
let calibre_port = 6767 in
# Calibre trusts writes only from this loopback address, which only the
# Bookshelf upload endpoint binds; local proxies such as Folio's use 127.0.0.1.
let calibre_intake_source_address = "127.0.0.2" in
let rustfs_api_port = 39000 in
let rustfs_console_port = 39001 in
let rustfs_niks3_api_port = 39500 in
let rustfs_niks3_console_port = 39501 in
let rustfs_topology_wait_timeout_seconds = 120 in
let rustfs_aspen1_address = "100.100.103.95" in
let rustfs_aspen3_address = "100.108.13.4" in
let rustfs_britton_desktop_address = "100.110.43.11" in
let rustfs_aspen1_data_dir = "/var/lib/rustfs-cluster" in
let rustfs_aspen3_data_dir = "/mnt/usb4-nvme/rustfs-cluster" in
let rustfs_britton_desktop_data_dir = "/datapool/rustfs-cluster" in
let rustfs_niks3_bind_address = rustfs_aspen1_address in
let rustfs_niks3_data_dir = "/var/lib/rustfs-niks3-cache" in
let rustfs_niks3_resource_weight = 10 in
let rustfs_niks3_nice = 10 in
let rustfs_niks3_oom_score_adjust = 500 in
let rustfs_backup_retention_days = 14 in
let rustfs_cluster_endpoints = [
  "http://%{rustfs_aspen1_address}:%{rustfs_api_port}%{rustfs_aspen1_data_dir}",
  "http://%{rustfs_aspen3_address}:%{rustfs_api_port}%{rustfs_aspen3_data_dir}",
  "http://%{rustfs_britton_desktop_address}:%{rustfs_api_port}%{rustfs_britton_desktop_data_dir}",
]
in
let rustfs_cluster_settings = fun bind_address data_dir =>
  {
    mode = "distributed",
    serviceName = "rustfs",
    dataDir = data_dir,
    bindAddress = bind_address,
    apiPort = rustfs_api_port,
    consolePort = rustfs_console_port,
    enableConsole = true,
    openFirewall = true,
    firewallInterface = "tailscale0",
    clusterEndpoints = rustfs_cluster_endpoints,
    topologyWaitMode = "bounded",
    topologyWaitTimeoutSeconds = rustfs_topology_wait_timeout_seconds,
  }
in
let rustfs_niks3_settings = {
  mode = "single",
  serviceName = "rustfs-niks3-cache",
  dataDir = rustfs_niks3_data_dir,
  bindAddress = rustfs_niks3_bind_address,
  apiPort = rustfs_niks3_api_port,
  consolePort = rustfs_niks3_console_port,
  enableConsole = false,
  openFirewall = true,
  firewallInterface = "tailscale0",
  clusterEndpoints = [],
  topologyWaitMode = "fail-fast",
  topologyWaitTimeoutSeconds = rustfs_topology_wait_timeout_seconds,
  cpuWeight = rustfs_niks3_resource_weight,
  ioWeight = rustfs_niks3_resource_weight,
  nice = rustfs_niks3_nice,
  oomScoreAdjust = rustfs_niks3_oom_score_adjust,
}
in
let rustfs_authority_backup_settings = {
  sourceEndpoint = "http://%{rustfs_britton_desktop_address}:%{rustfs_api_port}",
  buckets = [
    "onix-celld-lab",
    "onix-site-celld",
    "onix-niks3-metadata-backup",
  ],
  targetDir = "/datapool/rustfs-authority-backup",
  schedule = "*-*-* 02:45:00",
  retentionDays = rustfs_backup_retention_days,
  adminGenerator = "rustfs-rustfs-cluster",
  restoreProbeBucket = "onix-restore-probe",
}
in
let celld_public_port = 39200 in
let celld_internal_port = 39201 in
let celld_bucket_name = "onix-celld-lab" in
let celld_region = "us-east-1" in
let celld_access_key_id = "celld-lab" in
let celld_state_dir = "/var/lib/celld-lab" in
let celld_lease_ttl_milliseconds = 10000 in
let celld_restart_delay_seconds = 10 in
let celld_shutdown_drain_milliseconds = 25000 in
let celld_fleet_settings = fun bind_address provision_storage =>
  {
    runtimeName = "celld",
    stateDir = celld_state_dir,
    bindAddress = bind_address,
    storageEndpoint = "http://%{bind_address}:%{rustfs_api_port}",
    bucketName = celld_bucket_name,
    region = celld_region,
    accessKeyId = celld_access_key_id,
    publisherUser = null,
    publicPort = celld_public_port,
    internalPort = celld_internal_port,
    openFirewall = true,
    firewallInterface = "tailscale0",
    provisionStorage = provision_storage,
    rustfsAdminGenerator = "rustfs-rustfs-cluster",
    deployCounter = true,
    leaseTtlMilliseconds = celld_lease_ttl_milliseconds,
    restartDelaySeconds = celld_restart_delay_seconds,
    shutdownDrainMilliseconds = celld_shutdown_drain_milliseconds,
  }
in
let site_celld_public_port = 32110 in
let site_celld_internal_port = 32111 in
let site_celld_backend_port = 32112 in
let site_celld_bucket_name = "onix-site-celld" in
let site_celld_access_key_id = "celld-site" in
let site_celld_state_dir = "/var/lib/celld-site" in
let site_celld_publisher_user = "brittonr" in
let site_celld_fleet_settings = fun bind_address provision_storage =>
  {
    runtimeName = "celld-site",
    stateDir = site_celld_state_dir,
    bindAddress = bind_address,
    storageEndpoint = "http://%{bind_address}:%{rustfs_api_port}",
    bucketName = site_celld_bucket_name,
    region = celld_region,
    accessKeyId = site_celld_access_key_id,
    publisherUser = site_celld_publisher_user,
    publicPort = site_celld_public_port,
    internalPort = site_celld_internal_port,
    stripTrailingSlashProxy = true,
    backendPort = site_celld_backend_port,
    openFirewall = true,
    firewallInterface = "tailscale0",
    provisionStorage = provision_storage,
    rustfsAdminGenerator = "rustfs-rustfs-cluster",
    deployCounter = false,
    leaseTtlMilliseconds = celld_lease_ttl_milliseconds,
    restartDelaySeconds = celld_restart_delay_seconds,
    shutdownDrainMilliseconds = celld_shutdown_drain_milliseconds,
  }
in
let kache_cache_max_size = "32GiB" in
let kache_aspen1_cache_dir = "/var/cache/kache-nix/user-brittonr" in
let kache_aspen3_cache_dir = "/var/cache/kache-nix/user-brittonr" in
let kache_britton_desktop_cache_dir = "/var/cache/kache-nix/user-brittonr" in
let kache_restart_delay_seconds = 5 in
let kache_remote_settings = fun bind_address cache_dir provision_storage =>
  {
    cacheDir = cache_dir,
    cacheMaxSize = kache_cache_max_size,
    serviceUser = "brittonr",
    storageEndpoint = "http://%{bind_address}:%{rustfs_api_port}",
    bucketName = "onix-kache",
    region = "us-east-1",
    prefix = "artifacts",
    accessKeyId = "kache-remote",
    provisionStorage = provision_storage,
    rustfsAdminGenerator = "rustfs-rustfs-cluster",
    restartDelaySeconds = kache_restart_delay_seconds,
  }
in
let niks3_port = 39400 in
let niks3_metadata_backup_bucket = "onix-niks3-metadata-backup" in
let niks3_metadata_backup_directory = "/var/backup/niks3" in
let niks3_metadata_backup_schedule = "*-*-* 02:15:00" in
let niks3_server_url = "http://%{rustfs_aspen1_address}:%{niks3_port}" in
let niks3_server_settings = {
  bindAddress = rustfs_aspen1_address,
  port = niks3_port,
  storageEndpoint = "http://%{rustfs_niks3_bind_address}:%{rustfs_niks3_api_port}",
  storageServiceName = "rustfs-niks3-cache",
  bucketName = "onix-niks3",
  region = "us-east-1",
  accessKeyId = "niks3-cache",
  provisionStorage = true,
  rustfsAdminGenerator = "rustfs-niks3-storage",
  openFirewall = true,
  firewallInterface = "tailscale0",
  gcOlderThan = "720h",
  gcFailedUploadsOlderThan = "6h",
  gcSchedule = "daily",
  maxNarSize = "8G",
  metadataBackupEnabled = true,
  metadataBackupEndpoint = "http://%{rustfs_aspen1_address}:%{rustfs_api_port}",
  metadataBackupBucket = niks3_metadata_backup_bucket,
  metadataBackupAccessKeyId = "niks3-metadata-backup",
  metadataBackupAdminGenerator = "rustfs-rustfs-cluster",
  metadataBackupDirectory = niks3_metadata_backup_directory,
  metadataBackupSchedule = niks3_metadata_backup_schedule,
}
in
let niks3_upload_batch_size = 1 in
let niks3_upload_idle_exit_timeout_seconds = 0 in
let niks3_max_concurrent_uploads = 1 in
let niks3_uploader_settings = fun local_address =>
  {
    serverUrl = niks3_server_url,
    automaticUploads = false,
    maintenanceMarker = "/run/niks3-maintenance-window",
    maintenanceGuardUrls = [
      "http://%{local_address}:%{rustfs_api_port}/health",
      "http://%{local_address}:%{celld_public_port}/__celld/health",
    ],
    batchSize = niks3_upload_batch_size,
    idleExitTimeoutSeconds = niks3_upload_idle_exit_timeout_seconds,
    maxConcurrentUploads = niks3_max_concurrent_uploads,
    verifyS3Integrity = true,
  }
in
let farm_clients = ["bonsai", "aspen3", "britton-desktop"] in
let farm_workers = ["aspen1", "aspen2"] in
let farm_node_port = 50052 in
let farm_scheduler = "%{rustfs_aspen1_address}:%{farm_node_port}" in
let farm_node_settings = fun node_address is_scheduler =>
  {
    address = node_address,
    port = farm_node_port,
    schedulerAddress = if is_scheduler then "" else farm_scheduler,
    isScheduler = is_scheduler,
    maxJobs = 16,
    minFree = "100G",
    cacheUrl = niks3_server_url,
    cacheInstance = "nix-cache",
    allowedClients = farm_clients,
    workerNames = farm_workers,
    balancerNames = ["aspen1"],
  }
in
let farm_client_settings = {
  hostName = "aspen1.local",
  hostAddress = rustfs_aspen1_address,
  port = 50051,
  systems = ["x86_64-linux"],
  supportedFeatures = ["nixos-test", "big-parallel", "kvm"],
  maxJobs = 32,
  cacheUrl = niks3_server_url,
}
in
{
  instances = {

    # ========== Core Infrastructure ==========

    sshd = {
      module.name = "sshd",
      roles = {
        server.tags.nixos = {},
        client = {
          tags.nixos = {},
          settings.certificate.searchDomains = ["local"],
        },
      },
    },

    "store-maintenance" = {
      module = { name = "nix-gc", input = "self" },
      roles.default = {
        tags.nixos = {},
        settings = {
          retentionDays = 14,
          schedule = "daily",
          optimizeStore = true,
          autoOptimise = true,
        },
      },
    },

    # r[impl onix.rustfs_cluster.composition]
    "rustfs-cluster" = {
      module = { name = "rustfs", input = "self" },
      roles = {
        server.machines = {
          aspen1.settings = rustfs_cluster_settings rustfs_aspen1_address rustfs_aspen1_data_dir,
          aspen3.settings = rustfs_cluster_settings rustfs_aspen3_address rustfs_aspen3_data_dir,
          britton-desktop.settings = rustfs_cluster_settings rustfs_britton_desktop_address rustfs_britton_desktop_data_dir,
        },
        backup.machines.britton-desktop.settings = rustfs_authority_backup_settings,
      },
    },

    # r[impl onix.rustfs_build_caches.niks3.isolation]
    "niks3-storage" = {
      module = { name = "rustfs", input = "self" },
      roles.server.machines.aspen1.settings = rustfs_niks3_settings,
    },

    # r[impl onix.celld_rustfs.composition]
    "celld-lab" = {
      module = { name = "celld", input = "self" },
      roles.server.machines = {
        aspen1.settings = celld_fleet_settings rustfs_aspen1_address true,
        aspen3.settings = celld_fleet_settings rustfs_aspen3_address false,
        britton-desktop.settings = celld_fleet_settings rustfs_britton_desktop_address false,
      },
    },

    # r[impl onix.site_celld_fleet.composition]
    "site-celld" = {
      module = { name = "celld", input = "self" },
      roles.server.machines = {
        aspen3.settings = site_celld_fleet_settings rustfs_aspen3_address true,
        britton-desktop.settings = site_celld_fleet_settings rustfs_britton_desktop_address false,
      },
    },

    # r[impl onix.rustfs_build_caches.kache]
    "kache-remote" = {
      module = { name = "kache-rustfs", input = "self" },
      roles.client.machines = {
        aspen1.settings = kache_remote_settings rustfs_aspen1_address kache_aspen1_cache_dir false,
        # Keep aspen3's Kache cache on local root storage backed by aspen1's
        # always-online RustFS so Rust builds stay cached when the USB4 NVMe is absent.
        aspen3.settings = kache_remote_settings rustfs_aspen1_address kache_aspen3_cache_dir false,
        britton-desktop.settings = kache_remote_settings rustfs_britton_desktop_address kache_britton_desktop_cache_dir true,
      },
    },

    # r[impl onix.rustfs_build_caches.niks3]
    # r[impl onix.rustfs_build_caches.uploaders]
    "nix-cache" = {
      module = { name = "niks3", input = "self" },
      roles = {
        server.machines.aspen1.settings = niks3_server_settings,
        uploader.machines = {
          aspen1.settings = niks3_uploader_settings rustfs_aspen1_address,
          # Farm publication is independent of these maintenance-only queues.
          # Aspen2 has no Celld authority; its manual drain checks Aspen1.
          aspen2.settings = niks3_uploader_settings rustfs_aspen1_address,
          aspen3.settings = niks3_uploader_settings rustfs_aspen3_address,
          britton-desktop.settings = niks3_uploader_settings rustfs_britton_desktop_address,
        },
      },
    },

    # r[impl onix.build_farm.topology]
    # r[impl onix.build_farm.publication]
    "nix-build-farm" = {
      module = { name = "nix-build-farm", input = "self" },
      roles = {
        node.machines = {
          aspen1.settings = farm_node_settings rustfs_aspen1_address true,
          aspen2.settings = farm_node_settings "100.82.25.30" false,
        },
        balancer.machines.aspen1.settings = {
          hostName = "aspen1.local",
          port = 50051,
          schedulerAddress = farm_scheduler,
          systems = ["x86_64-linux"],
        },
        client.machines =
          std.array.fold_left
            (fun machines name =>
              std.record.insert name { settings = farm_client_settings } machines
            )
            {}
            farm_clients,
      },
    },

    # r[impl onix.bookshelf.storage]
    # r[impl onix.bookshelf.network]
    # r[impl onix.bookshelf.intake]
    "bookshelf-private" = {
      module = { name = "bookshelf", input = "self" },
      roles.server.machines.britton-desktop.settings = {
        sourceDir = bookshelf_source_dir,
        libraryDir = bookshelf_library_dir,
        bindAddress = bookshelf_address,
        port = bookshelf_port,
        siteUrl = "http://%{bookshelf_address}:%{bookshelf_port}",
        readOnly = false,
        openFirewall = true,
        firewallInterface = "tailscale0",
        restartDelaySeconds = bookshelf_restart_delay_seconds,
        intakeEnable = true,
        intakePort = bookshelf_intake_port,
        intakeMaxMegabytes = bookshelf_intake_max_megabytes,
        intakeCalibreUrl = "http://127.0.0.1:%{calibre_port}",
        intakeCalibreLibraryId = "Calibre_Library",
        intakeCalibreSourceAddress = calibre_intake_source_address,
      },
    },

    "kache-nix-rust-britton-desktop" = {
      module = { name = "kache-nix-rust", input = "self" },
      roles.default.machines.britton-desktop.settings = {
        enable = true,
        cacheDir = "/var/cache/kache-nix",
        exposeSandboxPath = true,
        zfsDataset = "datapool/kache-nix",
        keySalt = "changebot-crane-pilot-v1",
      },
    },

    # ========== Networking ==========

    "br-tailnet" = {
      module = { name = "tailscale", input = "self" },
      roles.peer = {
        tags."tailnet-brittonr" = {},
        tags."dgx-spark" = {},
        # Borg requires OpenSSH's repository-restricted authorized-key commands.
        machines.aspen1.settings.enableSSH = false,
        machines.britton-desktop.settings.enableSSH = false,
        settings = {
          enableSSH = true,
          exitNode = false,
          enableHostAliases = true,
        },
      },
    },

    "tailscale-traefik-desktop" = {
      module = { name = "tailscale-traefik", input = "self" },
      roles.server = {
        tags."traefik-desktop" = {},
        settings = {
          domain = "onix.computer",
          email = "admin@onix.computer",
          services = {
            homepage = {
              subdomain = "home",
              public = false,
            },
          },
          additionalSubdomains = ["ci"],
          tailscaleSSH = false,
          tailscaleExitNode = false,
          traefikDashboard = true,
          securityHeaders = true,
          dnsPropagationCheck = false,
        },
      },
    },

    "iroh-ssh-aspen3" = {
      module = { name = "iroh-ssh", input = "self" },
      roles.peer.machines.aspen3 = {},
    },

    "iroh-ssh-britton-desktop" = {
      module = { name = "iroh-ssh", input = "self" },
      roles.peer.machines.britton-desktop = {},
    },

    "iroh-ssh-bonsai" = {
      module = { name = "iroh-ssh", input = "self" },
      roles.peer.machines.bonsai = {},
    },

    "iroh-ssh-dgx-spark" = {
      module = { name = "iroh-ssh", input = "self" },
      roles.peer.tags."dgx-spark" = {},
    },

    "cloudflare-brittonr" = {
      module = { name = "cloudflare-tunnel", input = "self" },
      roles.default.machines.aspen1 = {
        settings = {
          tunnelName = "aspen1-services",
          ingress = {
            "vault.robitzs.ch" = "http://localhost:8222",
            "auth.robitzs.ch" = "http://localhost:9081",
            "buildbot.blr.dev" = "http://localhost:80",
            "matrix.onix.computer" = "http://localhost:80",
            "onix.computer" = "http://localhost:80",
            "git.onix.computer" = "http://127.0.0.1:%{radicle_https_origin_port}",
          },
        },
      },
    },

    # ========== Monitoring ==========

    monitoring = {
      module = { name = "prometheus", input = "self" },
      roles = {
        server = {
          tags.monitoring = {},
          settings = {
            enableAutoDiscovery = true,
            discoveryMethod = "tailscale",
            port = 9090,
            globalConfig = {
              scrape_interval = "15s",
              evaluation_interval = "15s",
            },
            retentionTime = "30d",
            additionalScrapeConfigs = [
              {
                job_name = "prometheus",
                static_configs = [
                  { targets = ["localhost:9090"] },
                ],
              },
            ],
            httpProbeTargets = [
              "http://%{rustfs_aspen1_address}:%{rustfs_api_port}/health",
              "http://%{rustfs_aspen3_address}:%{rustfs_api_port}/health",
              "http://%{rustfs_britton_desktop_address}:%{rustfs_api_port}/health",
              "http://%{rustfs_aspen1_address}:%{celld_public_port}/__celld/health",
              "http://%{rustfs_aspen3_address}:%{celld_public_port}/__celld/health",
              "http://%{rustfs_britton_desktop_address}:%{celld_public_port}/__celld/health",
              "http://%{rustfs_aspen3_address}:%{site_celld_public_port}/__celld/health",
              "http://%{rustfs_britton_desktop_address}:%{site_celld_public_port}/__celld/health",
              "%{niks3_server_url}/nix-cache-info",
            ],
            rules = prom_rules,
          },
        },
        exporter = {
          tags.prometheus = {},
          settings = {
            exporterType = "node",
            port = 9100,
            enabledCollectors = [
              "systemd",
              "textfile",
              "processes",
              "mountstats",
              "meminfo",
              "loadavg",
              "filesystem",
              "cpu",
              "hwmon",
              "cpufreq",
              "powersupplyclass",
              "rapl",
            ],
          },
        },
      },
    },

    "systemd-monitoring" = {
      module = { name = "prometheus", input = "self" },
      roles.exporter = {
        tags.prometheus = {},
        settings = {
          exporterType = "systemd",
          port = 9558,
        },
      },
    },

    grafana = {
      module = { name = "grafana", input = "self" },
      roles.server = {
        tags.monitoring = {},
        settings = {
          enablePrometheusIntegration = true,
          settings = {
            server = {
              http_addr = "0.0.0.0",
              http_port = 3000,
              domain = "grafana.local",
              root_url = "https://%(domain)s/",
              enable_gzip = true,
            },
            security.admin_user = "admin",
            analytics = {
              reporting_enabled = false,
              check_for_updates = false,
            },
            users = {
              allow_sign_up = false,
              default_theme = "dark",
            },
            feature_toggles.enable = "publicDashboards",
            database = {
              type = "sqlite3",
              path = "/var/lib/grafana/data/grafana.db",
            },
          },
        },
      },
    },

    "loki-blr" = {
      module = { name = "loki", input = "self" },
      roles.server = {
        tags.monitoring = {},
        settings = {
          enableAlloy = true,
          configuration = {
            auth_enabled = false,
            server = {
              http_listen_port = 3100,
              grpc_listen_port = 9096,
            },
            common = {
              instance_addr = "127.0.0.1",
              path_prefix = "/var/lib/loki",
              storage.filesystem = {
                chunks_directory = "/var/lib/loki/chunks",
                rules_directory = "/var/lib/loki/rules",
              },
              replication_factor = 1,
              ring.kvstore.store = "inmemory",
            },
            schema_config.configs = [
              {
                from = "2020-10-24",
                store = "tsdb",
                object_store = "filesystem",
                schema = "v13",
                index = {
                  prefix = "index_",
                  period = "24h",
                },
              },
            ],
            ruler.alertmanager_url = "http://localhost:9093",
            limits_config = {
              retention_period = "30d",
              reject_old_samples = true,
              reject_old_samples_max_age = "168h",
              ingestion_rate_mb = 10,
              ingestion_burst_size_mb = 20,
              per_stream_rate_limit = "5MB",
              per_stream_rate_limit_burst = "20MB",
            },
            compactor = {
              working_directory = "/var/lib/loki/compactor",
              retention_enabled = true,
              delete_request_store = "filesystem",
            },
            querier.max_concurrent = 20,
          },
          additionalFileScrapes = [
            { name = "varlogs", path = "/var/log/*.log", labels = { job = "varlogs" } },
          ],
        },
      },
    },

    # ========== LLM & AI ==========

    # r[impl onix.research-tools.private-deployment]
    "arxiv-aspen2" = {
      module = { name = "arxiv-corpus", input = "self" },
      roles.server.machines.aspen2.settings.host = mesh_aspen2_address,
    },

    "laya-aspen1" = {
      module = { name = "laya", input = "self" },
      roles.server.machines.aspen1.settings = {
        backend = "vulkan-compensated-fp32",
        host = "127.0.0.1",
        port = 7999,
      },
    },

    "laya-aspen2" = {
      module = { name = "laya", input = "self" },
      roles.server.machines.aspen2.settings.host = mesh_aspen2_address,
    },

    "laya-aspen3" = {
      module = { name = "laya", input = "self" },
      roles.server.machines.aspen3.settings.host = mesh_aspen3_address,
    },

    llm = {
      module = { name = "llm", input = "self" },
      roles = {
        server = {
          tags.llm = {},
          settings = {
            serviceType = "ollama",
            port = 11434,
            host = "0.0.0.0",
            enableGPU = true,
            models = ["qwen3.5:9b"],
            model = null,
          },
        },
        client = {
          tags."llm-client" = {},
          settings = {
            clientType = "ollama",
            extraPackages = ["curl", "jq"],
          },
        },
      },
    },

    # r[impl onix.aspen1.qwen_flash.serving]
    # r[impl onix.aspen1.qwen_flash.exclusivity]
    # Retain Aspen1's stopped Qwen backend and model state. diffusion-gemma.nix
    # masks this unit while DiffusionGemma owns the GPU and mesh route.
    "qwen38-flash-next-aspen1" = {
      module = { name = "llamacpp-server", input = "self" },
      roles.server.machines.aspen1.settings = qwen_flash_settings,
    },

    "lemonade-aspen3" = {
      module = { name = "lemonade", input = "self" },
      roles.default.machines.aspen3.settings = {
        backend = "rocm",
        customModels = {
          "Ornith-1.0-9B-Q8_0" = ornith_9b_q8,
          "Ornith-1.0-35B-Q4_K_M" = ornith_35b_q4,
          "Qwen3.6-35B-A3B" = {
            checkpoint = "unsloth/Qwen3.6-35B-A3B-GGUF:Q8_0",
            recipe = "llamacpp",
            size = 35,
          },
          "VibeThinker-3B" = {
            checkpoint = "prithivMLmods/VibeThinker-3B-GGUF:Q8_0",
            recipe = "llamacpp",
            size = 3,
          },
        },
        # r[onix.aspen3.ornith.model]
        models = ["user.Qwen3.6-35B-A3B", "user.VibeThinker-3B", "Whisper-Large-v3-Turbo", ornith_9b_q8_model, ornith_35b_q4_model],
        contextSize = 131072,
        globalTimeout = 0,
        extraArgs = "--no-mmap -fa on --cache-type-k q8_0 --cache-type-v q8_0 -b 8192 -ub 4096 -np 1",
      },
    },

    # r[impl onix.radicle_node.hosting]
    "radicle-forge-bootstrap" = {
      module = { name = "radicle-node", input = "self" },
      roles.default.machines.aspen1.settings = {
        expectedHost = "aspen1",
        deploymentTarget = "root@aspen1.local",
        expectedNodeFingerprint = "SHA256:zwNJTV2uBfWYcFXeFJs+eAfatqahgK8KKe+4gdGkOSE",
        alias = "aspen1-radicle",
        failureDomain = "aspen-primary-site",
        monitoringRequired = true,
        nodeListenAddress = radicle_node_address,
        nodeListenPort = radicle_node_port,
        nodeFirewallInterface = "tailscale0",
        externalAddress = "%{radicle_node_address}:%{radicle_node_port}",
        seedRepositories = radicle_source_rids,
        privateSeedRepositories = radicle_private_source_rids,
        httpdEnabled = true,
        httpListenAddress = "127.0.0.1",
        httpListenPort = radicle_http_port,
        httpsEnabled = true,
        httpsServerName = "git.onix.computer",
        httpsTransport = "cloudflare-tunnel",
        httpsOriginListenAddress = "127.0.0.1",
        httpsOriginListenPort = radicle_https_origin_port,
        httpsGitRepositories = radicle_source_rids,
        backupEnabled = true,
        backupTargetHost = radicle_backup_target_host,
        backupTargetAddress = radicle_backup_target_address,
        backupTargetFailureDomain = radicle_backup_target_failure_domain,
        backupRepositoryPath = radicle_backup_repository_path,
        backupDataset = radicle_backup_dataset,
        backupDatasetQuotaGiB = radicle_backup_dataset_quota_gib,
        backupRetentionDaily = radicle_backup_retention_daily,
        backupRetentionWeekly = radicle_backup_retention_weekly,
        backupManifestAlgorithm = "blake3",
        minimumSignedRefsFeature = "parent",
        pinnedRepositories = [],
      },
    },

    # r[impl onix.radicle_ci.configuration]
    "radicle-forge-ci" = {
      module = { name = "radicle-ci-runner", input = "self" },
      roles.default.machines.aspen1.settings = {
        expectedHost = "aspen1",
        deploymentTarget = "root@aspen1.local",
        rid = bounded_exec_rid,
        signedRefsFeature = "parent",
        productionSeedNodeId = radicle_production_seed_node_id,
        productionSeedAddress = "%{radicle_node_address}:%{radicle_node_port}",
        reviewedCommit = radicle_reviewed_commit,
        policyBlake3 = radicle_ci_policy_blake3,
        checkName = "onix/ci/v1",
        expectedBotPublicKey = radicle_ci_bot_public_key,
        expectedBotNodeId = radicle_ci_bot_node_id,
        expectedBotFingerprint = radicle_ci_bot_fingerprint,
        delegates = radicle_delegates,
        cargoTomlBlake3 = "fbc25f533c51ae38af3b3e5bc24af86bd044fb662f52ca5c2d96d9d5e2339bea",
        cargoLockBlake3 = "a9698c9d63e41054d9f3fe09b16b1a191c4ce73222ca50f13197ac8ccc166a0a",
        flakeNixBlake3 = "22dde6af86c05e8d466e9208bbd785d5d503b4d0e796d1c41200b8dc74016e26",
        flakeLockBlake3 = "8f16f066737c44b0447f9bd86b89dca822183909d90563c097765f098e5abae4",
        scanSchedule = radicle_ci_scan_schedule,
      },
    },

    # r[impl onix.kiln_aspen_canary.composition.accepted]
    "kiln-aspen-private-canary" = {
      module = { name = "kiln-aspen-canary", input = "self" },
      roles.default.machines.britton-desktop.settings = {
        enable = true,
        runtimeName = "kiln-aspen-canary",
        hostStateDir = "/var/lib/kiln-aspen-canary/host",
        latticeStateDir = "/var/lib/kiln-aspen-canary/lattice",
        hostUid = kiln_aspen_canary_host_uid,
        latticeUid = kiln_aspen_canary_lattice_uid,
        maximumRequests = kiln_aspen_canary_maximum_requests,
        timeoutMilliseconds = kiln_aspen_canary_timeout_milliseconds,
      },
    },

    # r[impl onix.radicle_ci.aspen_composition.accepted]
    # r[impl onix.radicle_ci.aspen_authority.accepted]
    "seaglass-kiln-aspen-production" = {
      module = { name = "kiln-aspen-radicle-ci", input = "self" },
      roles.default.machines.britton-desktop.settings = {
        enable = true,
        runtimeName = "kiln-aspen-ci",
        routeMode = "aspen",
        hostStateDir = "/var/lib/kiln-aspen-radicle-ci/host",
        latticeStateDir = "/var/lib/kiln-aspen-radicle-ci/lattice",
        sourcePath = "/var/lib/radicle/storage/z3xXXCQXCTquvAawh41YYs8yC8xmk",
        sourceView = "/var/lib/kiln-aspen-radicle-ci/source/seaglass.git",
        reportPath = "/var/lib/radicle-ci/reports/aspen",
        reportView = "/var/lib/kiln-aspen-radicle-ci/report-view",
        repository = radicle_seaglass_rid,
        reportNamespace = "seaglass",
        reportBaseUrl = "https://ci.onix.computer/reports/aspen",
        hostUid = kiln_aspen_ci_host_uid,
        latticeUid = kiln_aspen_ci_lattice_uid,
        maximumRequests = kiln_aspen_ci_maximum_requests,
        requestTimeoutMilliseconds = kiln_aspen_ci_request_timeout_milliseconds,
        providerTimeoutMilliseconds = kiln_aspen_ci_provider_timeout_milliseconds,
        providerStdoutMaxBytes = kiln_aspen_ci_output_max_bytes,
        providerStderrMaxBytes = kiln_aspen_ci_output_max_bytes,
        providerReportMaxBytes = kiln_aspen_ci_report_max_bytes,
        providerWrapperMaxBytes = kiln_aspen_ci_wrapper_max_bytes,
        providerPollMilliseconds = kiln_aspen_ci_provider_poll_milliseconds,
        providerTeardownTimeoutMilliseconds = kiln_aspen_ci_teardown_timeout_milliseconds,
        providerStageCollisionAttempts = kiln_aspen_ci_stage_collision_attempts,
      },
    },

    # r[impl onix.radicle_replica.deployment]
    "radicle-forge-secondary-seed" = {
      module = { name = "radicle-seed-replica", input = "self" },
      roles.default.machines.britton-desktop.settings = {
        expectedHost = "britton-desktop",
        deploymentTarget = "root@%{radicle_desktop_replica_address}",
        expectedNodeFingerprint = radicle_desktop_replica_node_fingerprint,
        alias = "britton-desktop-radicle",
        failureDomain = "britton-desktop-workstation",
        monitoringRequired = true,
        nodeListenAddress = radicle_desktop_replica_address,
        nodeListenPort = radicle_node_port,
        nodeFirewallInterface = "tailscale0",
        externalAddress = "%{radicle_desktop_replica_address}:%{radicle_node_port}",
        seedRepositories = radicle_source_rids,
        # Static peers stop the replica's unbounded dial loop to unreviewed
        # peers; it keeps sessions to Aspen1 and the Aspen3 replica only.
        staticPeers = [
          "%{radicle_production_seed_node_id}@%{radicle_node_address}:%{std.to_string radicle_node_port}",
          "%{radicle_aspen3_replica_node_id}@%{radicle_aspen3_replica_address}:%{std.to_string radicle_node_port}",
        ],
        privateSeedRepositories = radicle_private_source_rids,
        stateDirectory = "/var/lib/radicle",
        stateDataset = "datapool/radicle-seed",
        stateQuotaGiB = radicle_replica_state_quota_gib,
        minimumSignedRefsFeature = "parent",
      },
    },

    # r[impl onix.radicle_replica.deployment]
    # r[impl onix.radicle_replica.identity_distinct]
    "radicle-forge-aspen3-seed" = {
      module = { name = "radicle-seed-replica", input = "self" },
      roles.default.machines.aspen3.settings = {
        expectedHost = "aspen3",
        deploymentTarget = "root@aspen3",
        expectedNodeFingerprint = radicle_aspen3_replica_node_fingerprint,
        alias = "aspen3-radicle",
        failureDomain = "aspen3-mobile-workstation",
        monitoringRequired = true,
        nodeListenAddress = radicle_aspen3_replica_address,
        nodeListenPort = radicle_node_port,
        nodeFirewallInterface = "tailscale0",
        externalAddress = "%{radicle_aspen3_replica_address}:%{radicle_node_port}",
        seedRepositories = radicle_source_rids,
        privateSeedRepositories = radicle_private_source_rids,
        stateDirectory = "/var/lib/radicle",
        stateDataset = "zroot/radicle-seed",
        stateQuotaGiB = radicle_replica_state_quota_gib,
        minimumSignedRefsFeature = "parent",
      },
    },

    "radicle-forge-backup" = {
      module = { name = "borgbackup", input = "clan-core" },
      roles = {
        server.machines."%{radicle_backup_target_host}".settings = {
          address = radicle_backup_target_address,
          directory = radicle_backup_repository_path,
        },
        client.machines.aspen1.settings.startAt = radicle_backup_schedule,
      },
    },

    "mesh-llm-private-inference" = {
      module = { name = "mesh-llm", input = "self" },
      roles.default.machines = {
        # r[impl onix.diffusion-gemma.mesh]
        aspen1.settings = {
          mode = "seed",
          endpointUrl = mesh_aspen1_openai_endpoint_url,
          extraEndpoints.spark = "http://127.0.0.1:18999/v1",
          meshBindAddress = mesh_aspen1_address,
          backendUnit = "docker-diffusion-gemma.service",
          researchMode = "provider",
          researchLayaAddress = "127.0.0.1:7999",
          researchBackendUnits = ["laya-laya-aspen1.service"],
        },
        aspen2.settings = {
          mode = "joiner",
          # r[impl onix.mesh_llm.sidecar.research_only]
          # No local inference backend: Qwen3.8 Flash Next needs more memory
          # than aspen2 has. The node keeps providing research tools.
          endpointUrl = null,
          meshBindAddress = mesh_aspen2_address,
          researchMode = "provider",
          researchArxivAddress = "%{mesh_aspen2_address}:7998",
          researchLayaAddress = "%{mesh_aspen2_address}:7999",
          researchBackendUnits = ["arxiv-corpus-arxiv-aspen2.service", "laya-laya-aspen2.service"],
        },
        aspen3.settings = {
          mode = "joiner",
          endpointUrl = mesh_openai_endpoint_url,
          meshBindAddress = mesh_aspen3_address,
          backendUnit = "lemonade.service",
          researchMode = "provider",
          researchLayaAddress = "%{mesh_aspen3_address}:7999",
          researchBackendUnits = ["laya-laya-aspen3.service"],
        },
        # r[impl onix.underclass.mesh.route]
        britton-desktop.settings = {
          mode = "joiner",
          endpointUrl = mesh_desktop_openai_endpoint_url,
          extraEndpoints.underclass = "http://127.0.0.1:%{std.to_string underclass_mesh_gateway_port}/v1",
          meshBindAddress = mesh_desktop_address,
          backendUnit = "qwen38-p150x2.service",
          researchMode = "forwarder",
          researchTargetPeer = "78a2aff7b646eacd8a53f073b04c635a6ca38b9123443e0a73539acda302b08a",
          researchHttpBindAddress = mesh_desktop_address,
        },
      },
    },

    "mesh-llm-dgx-spark" = {
      module = { name = "mesh-llm", input = "self" },
      roles.default = {
        tags."dgx-spark" = {},
        settings = {
          mode = "joiner",
          endpointUrl = mesh_openai_endpoint_url,
          meshBindInterface = "tailscale0",
        },
      },
    },

    "llm-agents" = {
      module = { name = "llm-agents", input = "self" },
      roles.default = {
        tags."llm-client" = {},
        settings.packages = ["pi", "openspec", "hermes-agent"],
        # Grok Bot is xAI's Electron desktop agent, so it goes only to aspen3,
        # brittonr's interactive Niri workstation. The list-typed packages
        # setting concatenates with the role-level list, so aspen3 keeps the
        # shared CLI set. r[impl onix.llm_agents.grok_bot.scope]
        # Google's CLI (agy) and desktop app (antigravity) stay on aspen3.
        # r[impl onix.llm_agents.antigravity.scope]
        # r[impl onix.llm_agents.antigravity.source]
        # The Grok CLI (`grok`) is the TUI agent Herdr detects and resumes,
        # alongside the Electron Grok Bot desktop app.
        machines.aspen3.settings.packages = [
          "grok-bot",
          "grok",
          "antigravity-cli",
          "antigravity-hub",
        ],
        # The Antigravity CLI (`agy`) is used on the desktop workstation too.
        machines.britton-desktop.settings.packages = ["antigravity-cli"],
      },
    },

    # oh-my-pi's `omp` is a large self-contained agent build, so it widens the
    # llm-client CLI set on the two workstations that run it instead of
    # loading it onto every llm-client host. The instance is machine-scoped,
    # and the packages setting is list-typed, so each listed machine receives
    # exactly the agent named here. r[impl onix.llm_agents.omp.scope]
    "omp-agents" = {
      module = { name = "llm-agents", input = "self" },
      roles.default.machines = {
        britton-desktop.settings = {
          packages = ["omp"],
          ompUnderclass = true,
          # The desktop's enrolled Codex pool also serves the private mesh.
          underclassMeshGateway = true,
          underclassMeshPort = underclass_mesh_gateway_port,
          ompResearchTools = true,
          ompResearchUrl = "http://%{mesh_desktop_address}:7997",
        },
        # Aspen3 and Aspen1 share the desktop's enrolled pool over SSH instead of
        # running separately enrolled Underclass services.
        aspen3.settings = {
          packages = ["omp"],
          ompUnderclassRemoteHost = "britton-desktop",
        },
        aspen1.settings = {
          packages = ["omp"],
          ompUnderclassRemoteHost = "britton-desktop",
        },
        aspen2.settings = {
          packages = ["omp"],
          ompUnderclassRemoteHost = "britton-desktop",
        },
      },
    },

    "qwen-code-agents" = {
      module = { name = "llm-agents", input = "self" },
      roles.default = {
        tags."qwen-code-client" = {},
        settings.packages = ["qwen-code"],
      },
    },

    "thunderbird-desktop" = {
      module = { name = "thunderbird", input = "self" },
      roles.default.machines.britton-desktop.settings = {
        user = "brittonr",
        group = "users",
        userHome = "/home/brittonr",
        profileName = "onix",
        fullName = "Britton Richardson",
        fastmailLabel = "Fastmail",
        gmailLabel = "Gmail",
        gmailAuthMethod = "oauth2",
      },
    },

    "hermes-matrix-gateway" = {
      module = { name = "hermes-gateway", input = "self" },
      roles.default.machines.britton-desktop.settings = {
        user = "brittonr",
        group = "users",
        userHome = "/home/brittonr",
        hermesHome = "/home/brittonr/.hermes",
        workingDirectory = "/home/brittonr/git/onix-core",
        homeserver = "https://matrix.onix.computer",
        allowedUsers = [
          "@brittonr:onix.computer",
          "@brittonr_:matrix.org",
        ],
        requireMention = true,
        autoThread = true,
        reactions = true,
        enableEncryption = true,
        acceptInsecureLibolm = true,
      },
    },

    # ========== Web Services ==========

    "homepage-dashboard" = {
      module = { name = "homepage-dashboard", input = "self" },
      roles.server = {
        tags."homepage-server" = {},
        settings = {
          listenPort = 8082,
          allowedHosts = "localhost:8082,home.blr.dev",
          settings = {
            title = "Onix Services",
            theme = "dark",
            color = "slate",
            background = {
              image = "",
              blur = "sm",
              saturate = 50,
              brightness = 50,
              opacity = 50,
            },
          },
          widgets = [
            {
              search = {
                provider = "duckduckgo",
                target = "_blank",
              },
            },
            {
              datetime = {
                text_size = "lg",
                format = {
                  dateStyle = "long",
                  timeStyle = "short",
                  hour12 = false,
                },
              },
            },
          ],
        },
      },
    },

    "static-server-test" = {
      module = { name = "static-server", input = "self" },
      roles.server = {
        tags."static-test" = {},
        settings = {
          port = 8888,
          directory = "/var/www/test",
          createTestPage = true,
          testPageTitle = "Tailscale-Traefik Public Mode Test",
          serviceSuffix = "test",
          isPublic = true,
          domain = "blr.dev",
          subdomain = "test",
          testPageContent = "",
        },
      },
    },

    "static-server-demo" = {
      module = { name = "static-server", input = "self" },
      roles.server = {
        tags."static-demo" = {},
        settings = {
          port = 8889,
          directory = "/var/www/demo",
          createTestPage = true,
          testPageTitle = "Private Demo Server (Tailscale Only)",
          serviceSuffix = "demo",
          isPublic = false,
          domain = "blr.dev",
          subdomain = "demo",
          testPageContent = "",
        },
      },
    },

    # r[impl onix.bookshelf.calibre_write]
    calibre = {
      module = { name = "calibre-server", input = "self" },
      roles.server.machines.britton-desktop.settings = {
        libraries = ["/home/brittonr/Calibre Library"],
        host = "0.0.0.0",
        port = calibre_port,
        user = "brittonr",
        group = "brittonr",
        trustedIps = [calibre_intake_source_address],
      },
    },

    "searxng-aspen1" = {
      module = { name = "searxng", input = "self" },
      roles.server.machines.aspen1.settings = {
        baseUrl = "https://aspen1.bison-tailor.ts.net/",
        instanceName = "Onix Search",
        enableTidal = true,
        enableDeveloperEngines = true,
        enableKagi = true,
        kagiDefault = true,
        kagiHealthCheck = true,
        kagiTailscaleLogins = ["brittonrobitzsch@gmail.com"],
      },
    },

    "hister-desktop" = {
      module = { name = "hister", input = "self" },
      roles.server.machines.britton-desktop.settings = {
        port = 4433,
        bindAddress = "127.0.0.1",
      },
    },

    "brittonr-vault" = {
      module = { name = "vaultwarden", input = "self" },
      roles.server.machines.aspen1 = {},
    },

    harmonia = {
      module = { name = "harmonia", input = "self" },
      roles.server.machines.aspen1.settings = {
        port = 5000,
        priority = 30,
      },
    },

    buildbot = {
      module = { name = "buildbot", input = "self" },
      roles = {
        master.machines.aspen1.settings = {
          domain = "buildbot.blr.dev",
          useHTTPS = true,
          buildSystems = [
            "x86_64-linux",
            "aarch64-darwin",
            "aarch64-linux",
          ],
          admins = ["brittonr"],
          evalWorkerCount = 8,
          evalMaxMemorySize = 4096,
          outputsPath = "/var/www/buildbot/nix-outputs/",
          ntfyUrl = "https://ntfy.sh/onix-buildbot",
          workerName = "aspen1",
          workerCores = 16,
          github = {
            appId = 3086395,
            oauthId = "Ov23livGR1RdLhArTbJI",
            topic = "buildbot-nix-brittonr",
          },
          effectsSecrets."github:onixcomputer/onix-core" = true,
        },
        worker.machines.aspen1.settings.workers = 16,
      },
    },

    # ========== Media ==========

    upmpdcli = {
      module = { name = "upmpdcli", input = "self" },
      roles.server.tags.media = {},
    },

    syncthing = {
      module = { name = "syncthing", input = "self" },
      roles.peer = {
        tags.syncthing = {},
        settings = {
          user = "brittonr",
          dataDir = "/home/brittonr",
          openFirewall = true,
        },
      },
    },

    # ========== Cloud Hypervisor VMs ==========
    #
    # chv-dev1..3 were disabled in 67223eac (2026-03-24) because a host's
    # closure includes each guest's kernel, initrd and toplevel, and the
    # guest builds inside britton-desktop deploys hung on stale Nix locks for
    # hours; an unbootstrapped image also failed the unit at activation. The
    # module now skips a guest whose image is absent (ConditionPathExists) and
    # never restarts a running guest on a host switch. Build the guest
    # toplevels before deploying a host (docs/molten-raft-cohort.md).

    # chv-dev1 = {
    #   module = { name = "cloud-hypervisor-vm", input = "self" },
    #   roles.host.machines.britton-desktop.settings = {
    #     guestMachine = "chv-dev1",
    #     cpus = 4,
    #     memory = 4096,
    #     diskPath = "/var/lib/cloud-hypervisor/chv-dev1.img",
    #     tapInterface = "tap-chv-dev1",
    #     macAddress = "52:54:00:c0:ff:01",
    #     guestIp = "172.16.0.10",
    #   },
    # },

    # chv-dev2 = {
    #   module = { name = "cloud-hypervisor-vm", input = "self" },
    #   roles.host.machines.britton-desktop.settings = {
    #     guestMachine = "chv-dev2",
    #     cpus = 2,
    #     memory = 2048,
    #     diskPath = "/var/lib/cloud-hypervisor/chv-dev2.img",
    #     tapInterface = "tap-chv-dev2",
    #     macAddress = "52:54:00:c0:ff:02",
    #     guestIp = "172.16.0.11",
    #   },
    # },

    # chv-dev3 = {
    #   module = { name = "cloud-hypervisor-vm", input = "self" },
    #   roles.host.machines.britton-desktop.settings = {
    #     guestMachine = "chv-dev3",
    #     cpus = 2,
    #     memory = 2048,
    #     diskPath = "/var/lib/cloud-hypervisor/chv-dev3.img",
    #     tapInterface = "tap-chv-dev3",
    #     macAddress = "52:54:00:c0:ff:03",
    #     guestIp = "172.16.0.12",
    #   },
    # },

    # Molten raft cohort guests (docs/molten-raft-cohort.md): 2 vCPU, 4 GiB,
    # one raw image each, on the host's routed VM subnet
    # (inventory/tags/cloud-hypervisor-host.json). guestIp must match
    # inventory/tags/molten-raft-cohort.json; the host tag asserts it.
    molten-vm-bd1 = {
      module = { name = "cloud-hypervisor-vm", input = "self" },
      roles.host.machines.britton-desktop.settings = {
        guestMachine = "molten-vm-bd1",
        cpus = 2,
        memory = 4096,
        diskPath = "/var/lib/cloud-hypervisor/molten-vm-bd1.img",
        tapInterface = "tap-mvm-bd1",
        macAddress = "52:54:00:4d:00:01",
        guestIp = "172.16.0.21",
      },
    },

    molten-vm-bd2 = {
      module = { name = "cloud-hypervisor-vm", input = "self" },
      roles.host.machines.britton-desktop.settings = {
        guestMachine = "molten-vm-bd2",
        cpus = 2,
        memory = 4096,
        diskPath = "/var/lib/cloud-hypervisor/molten-vm-bd2.img",
        tapInterface = "tap-mvm-bd2",
        macAddress = "52:54:00:4d:00:02",
        guestIp = "172.16.0.22",
      },
    },

    molten-vm-a1-1 = {
      module = { name = "cloud-hypervisor-vm", input = "self" },
      roles.host.machines.aspen1.settings = {
        guestMachine = "molten-vm-a1-1",
        cpus = 2,
        memory = 4096,
        diskPath = "/var/lib/cloud-hypervisor/molten-vm-a1-1.img",
        tapInterface = "tap-mvm-a1-1",
        macAddress = "52:54:00:4d:01:01",
        guestIp = "172.16.1.21",
      },
    },

    molten-vm-a1-2 = {
      module = { name = "cloud-hypervisor-vm", input = "self" },
      roles.host.machines.aspen1.settings = {
        guestMachine = "molten-vm-a1-2",
        cpus = 2,
        memory = 4096,
        diskPath = "/var/lib/cloud-hypervisor/molten-vm-a1-2.img",
        tapInterface = "tap-mvm-a1-2",
        macAddress = "52:54:00:4d:01:02",
        guestIp = "172.16.1.22",
      },
    },

    molten-vm-a3-1 = {
      module = { name = "cloud-hypervisor-vm", input = "self" },
      roles.host.machines.aspen3.settings = {
        guestMachine = "molten-vm-a3-1",
        cpus = 2,
        memory = 4096,
        diskPath = "/var/lib/cloud-hypervisor/molten-vm-a3-1.img",
        tapInterface = "tap-mvm-a3-1",
        macAddress = "52:54:00:4d:02:01",
        guestIp = "172.16.2.21",
      },
    },

    # ========== Upstream clan-core services ==========
    # (borgbackup and matrix-synapse have extraModules stubs in .nix)

    borgbackup = {
      module = { name = "borgbackup", input = "clan-core" },
      roles = {
        server.machines.aspen1.settings = {
          address = "aspen1.local",
          directory = "/var/lib/borg",
        },
        client.tags.backup = {},
      },
    },

    # Primary off-site encrypted Restic backups on gemini@robitzs.ch (30 TiB, drive.file scope).
    "gdrive-backup-primary" = {
      module = { name = "gdrive-backup", input = "self" },
      roles.default = {
        settings = {
          remoteName = "google-drive",
          repoPrefix = "Onix-Restic-Fleet",
        },
        machines = {
          aspen1.settings = {
            schedule = "*-*-* 03:15:00",
            paths = [
              "/var/lib/vaultwarden",
              "/var/backups/renews-swarm",
              "/var/backup/niks3",
              "/var/lib/calibre-server",
              "/var/lib/audiobookshelf-main",
              "/var/lib/radicle",
            ],
          },
          britton-desktop.settings = {
            schedule = "*-*-* 03:45:00",
            paths = [
              "/home/brittonr/Documents",
              "/home/brittonr/Pictures",
              "/home/brittonr/Calibre Library",
              "/datapool/bookshelf",
              "/datapool/rustfs-authority-backup",
              "/var/lib/radicle-backup",
              "/home/brittonr/.omp/agent/sessions",
              "/home/brittonr/.pi/agent/sessions",
            ],
          },
          aspen3.settings = {
            schedule = "*-*-* 04:15:00",
            paths = [
              "/home/brittonr/Documents",
              "/home/brittonr/Pictures",
              "/home/brittonr/.omp/agent/sessions",
              "/home/brittonr/.pi/agent/sessions",
            ],
          },
        },
      },
    },

    # Independent second-account off-site mirror + bulk cold vault on brittonrobitzsch@gmail.com (30 TiB, drive.file scope).
    # Mirrors crown-jewel data to a second Google failure domain and provides `rclone-google-drive-personal`
    # / `restic-gdrive-backup-personal` CLIs for cold model weights, media archives, and dataset offloads.
    "gdrive-backup-personal" = {
      module = { name = "gdrive-backup", input = "self" },
      roles.default = {
        settings = {
          remoteName = "google-drive-personal",
          repoPrefix = "Onix-Restic-Personal",
        },
        machines = {
          aspen1.settings = {
            schedule = "*-*-* 04:45:00",
            paths = [
              "/var/lib/vaultwarden",
              "/var/backups/renews-swarm",
              "/var/backup/niks3",
              "/var/lib/calibre-server",
              "/var/lib/audiobookshelf-main",
            ],
          },
          britton-desktop.settings = {
            schedule = "*-*-* 05:15:00",
            paths = [
              "/home/brittonr/Documents",
              "/home/brittonr/Pictures",
              "/datapool/bookshelf",
              "/datapool/rustfs-authority-backup",
              "/var/lib/radicle-backup",
            ],
          },
          aspen3.settings = {
            schedule = "*-*-* 05:45:00",
            paths = [
              "/home/brittonr/Documents",
              "/home/brittonr/Pictures",
            ],
          },
        },
      },
    },

    # Unified 60 TiB client-side encrypted vault across both Google Drive accounts.
    # Mounted as a regular FUSE filesystem at /mnt/gdrive-vault on aspen1, britton-desktop,
    # and aspen3, and exposed as a Tailscale-only cold S3 gateway on aspen1:39100.
    "gdrive-vault" = {
      module = { name = "gdrive-backup", input = "self" },
      roles.vault = {
        settings = {
          primaryGenerator = "gdrive-backup-primary",
          primaryRemote = "google-drive",
          personalGenerator = "gdrive-backup-personal",
          personalRemote = "google-drive-personal",
          vaultFolder = "Onix-Vault",
          mountEnable = true,
          mountPoint = "/mnt/gdrive-vault",
          vfsCacheMaxSize = "20G",
          s3Endpoint = "http://100.100.103.95:39100",
        },
        machines = {
          aspen1.settings = {
            s3Enable = true,
            s3ListenAddress = "100.100.103.95",
            s3Port = 39100,
            s3AccessKeyId = "onix-gdrive-vault",
          },
          britton-desktop.settings = {},
          aspen3.settings = {},
        },
      },
    },

    matrix-synapse = {
      module = { name = "matrix-synapse", input = "clan-core" },
      roles.default.machines.aspen1.settings = {
        server_tld = "onix.computer",
        app_domain = "matrix.onix.computer",
        acmeEmail = "admin@onix.computer",
        users.brittonr.admin = true,
      },
    },
  },
} | Services | ValidateRefs | ValidateSettings
