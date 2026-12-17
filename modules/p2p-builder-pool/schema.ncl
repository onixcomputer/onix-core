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
  },
}
