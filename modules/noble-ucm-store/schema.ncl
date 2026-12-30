{
  peer = {
    storeDir = {
      type = "string",
      default = "/var/lib/noble-ucm/store",
      description = "Absolute path to the content-addressed Noble UCM store directory (mode 0700)",
    },
    bindAddr = {
      type = "string",
      default = "127.0.0.1:9441",
      description = "Bind IP:port for noble-ucm-serve (non-loopback requires secretKeyFile and non-empty allowedPeers)",
    },
    cacheServeEnable = {
      type = "bool",
      default = true,
      description = "Whether to run noble-ucm-cache-serve (NPC1 proof/fuzz/test HAMT QUIC sync) alongside ucm-serve",
    },
    cacheBindAddr = {
      type = "string",
      default = "127.0.0.1:9442",
      description = "Bind IP:port for noble-ucm-cache-serve (non-loopback requires secretKeyFile and non-empty allowedPeers)",
    },
    secretKeyFile = {
      type = "string",
      default = "/var/lib/noble-ucm/iroh-ed25519.key",
      description = "Absolute path to the persisted 0600 Ed25519 Iroh secret key file",
    },
    autoGenerateKey = {
      type = "bool",
      default = true,
      description = "Generate a 0600 Ed25519 secret key via noble-iroh-store ucm-keygen on first boot if secretKeyFile is absent",
    },
    allowedPeers = {
      type = "array_string",
      default = [],
      description = "Allowlisted remote Ed25519 EndpointIds permitted to connect under AuthenticatedBind",
    },
    pushMode = {
      type = "enum",
      values = ["read-only", "allow-authorized-peers"],
      default = "read-only",
      description = "Write policy for inbound ucm-push requests (defaults strictly read-only)",
    },
    allowPushPeers = {
      type = "array_string",
      default = [],
      description = "Subset of allowedPeers authorized to fast-forward branches via ucm-push when pushMode = allow-authorized-peers",
    },
    lmsReleasePubkeyFile = {
      type = "nullable_string",
      default = null,
      description = "Optional absolute path to the offline-provisioned SP 800-208 LMS production release public key",
    },
    execdSocketPath = {
      type = "nullable_string",
      default = "/run/noble-execd/execd.sock",
      description = "Optional Unix domain socket path for noble-execd Gate-17 execution daemon health/admission",
    },
    gcEnable = {
      type = "bool",
      default = true,
      description = "Enable periodic bounded shallow-history compaction via noble ucm gc --keep-last",
    },
    gcKeepLast = {
      type = "number",
      default = 64,
      description = "Number of recent snapshots retained per UCM branch during GC (1..=4096)",
    },
    gcSchedule = {
      type = "string",
      default = "daily",
      description = "Systemd OnCalendar schedule for noble-ucm-gc.timer",
    },
    healthProbeEnable = {
      type = "bool",
      default = true,
      description = "Enable periodic ucm-health probe exporting Prometheus textfile metrics",
    },
    prometheusTextfileDir = {
      type = "string",
      default = "/var/lib/prometheus-node-exporter-textfiles",
      description = "Directory where noble-ucm-health-probe writes atomic noble_ucm.prom metrics",
    },
    nobleBinary = {
      type = "string",
      default = "/run/current-system/sw/bin/noble",
      description = "Absolute path to the noble CLI binary",
    },
    irohStoreBinary = {
      type = "string",
      default = "/run/current-system/sw/bin/noble-iroh-store",
      description = "Absolute path to the noble-iroh-store binary",
    },
    memoryMax = {
      type = "string",
      default = "2G",
      description = "Systemd MemoryMax cgroup ceiling for each Noble UCM daemon",
    },
    cpuQuota = {
      type = "string",
      default = "200%",
      description = "Systemd CPUQuota cgroup ceiling for each Noble UCM daemon",
    },
  },
}
