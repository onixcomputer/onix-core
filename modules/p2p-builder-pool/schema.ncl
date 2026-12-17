{
  peer = {
    prefer = {
      type = "enum",
      values = ["here", "pool"],
      default = "here",
      description = "Placement preference when both local slots and the P2P builder pool are free",
    },
    relay = {
      type = "nullable_string",
      default = null,
      description = "Private Iroh relay URL for relay-first NAT rendezvous (null uses configured default)",
    },
    admissionMode = {
      type = "enum",
      values = ["quorum", "trusted-fleet", "replay-verified"],
      default = "quorum",
      description = "Zero-trust store admission policy for remote P2P builder outputs (never open ambient root)",
    },
    quorumMinBuilders = {
      type = "number",
      default = 2,
      description = "Minimum distinct-owner builders required for bit-for-bit quorum admission",
    },
    trustedBuilderKeys = {
      type = "array_string",
      default = [],
      description = "Explicitly allowlisted Ed25519 builder EndpointIds when admissionMode is trusted-fleet",
    },
    lendEnable = {
      type = "bool",
      default = false,
      description = "Whether this host lends bounded cgroup-capped CPU/memory slots to the P2P builder pool",
    },
    lendCpus = {
      type = "number",
      default = 4,
      description = "Maximum physical CPUs lent to the pool (enforced via systemd CPUQuota = lendCpus * 100%)",
    },
    lendMemory = {
      type = "string",
      default = "8G",
      description = "Maximum memory lent to the pool (enforced via systemd MemoryMax)",
    },
    lendJobs = {
      type = "number",
      default = 1,
      description = "Maximum concurrent pool builds hosted on this machine (must not exceed lendCpus)",
    },
    group = {
      type = "string",
      default = "wheel",
      description = "System group permitted to query local builder-pool status and link codes",
    },
    socketPath = {
      type = "string",
      default = "/run/p2p-builder-pool/socket",
      description = "Unix domain socket shared between the Nix build-hook shim and persistent pool daemon",
    },
    hookBinary = {
      type = "string",
      default = "/run/current-system/sw/bin/mantle-p2p-hook",
      description = "Absolute path to the zero-trust P2P build-hook binary",
    },
    daemonBinary = {
      type = "nullable_string",
      default = null,
      description = "Optional absolute path for the persistent pool daemon (null uses resolved mantle-p2p-hook; set to kiln binary path for live Iroh kiln pool daemon mode)",
    },
    peersFile = {
      type = "nullable_string",
      default = null,
      description = "Optional absolute path to a declarative fleet peers JSON manifest (e.g. /etc/kiln/mantle-cas-peers.json) passed via --peers-file",
    },
    listenPort = {
      type = "number",
      default = 7782,
      description = "UDP port bound by kiln pool daemon for Iroh QUIC transport (1..=65535)",
    },
    peerPort = {
      type = "number",
      default = 7782,
      description = "UDP port dialed when connecting to declarative peers from --peers-file (1..=65535)",
    },
    irohSecretKey = {
      type = "nullable_string",
      default = null,
      description = "Optional clean absolute path to read-only Ed25519 Iroh secret key file (e.g. /var/lib/kiln-mantle/cas/iroh-secret.key)",
    },
    executor = {
      type = "enum",
      values = ["auto", "mantle", "nix"],
      default = "auto",
      description = "Build executor backend used by kiln pool daemon (auto prefers Mantle when available, falling back to Nix)",
    },
    mantleBinary = {
      type = "nullable_string",
      default = null,
      description = "Optional clean absolute path to mantle binary (null auto-resolves inputs.mantle.packages.<system>.mantle-bin when present)",
    },
    openFirewall = {
      type = "bool",
      default = true,
      description = "Open listenPort/UDP in the host firewall for Iroh QUIC P2P builder pool traffic",
    },
  },
}
