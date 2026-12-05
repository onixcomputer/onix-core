# Fleet-wide Mantle executor provisioning: fast `mantle-bin` package, durable
# store/state directories, declarative Tailscale builder pool and enrolled
# Rust project manifests, and the bounded `mantle-rust-cache` Unix-socket
# compiler cache daemon.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  fleet = import ../kiln-fleet/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  json = pkgs.formats.json { };

  account = config.users.users.${fleet.user};
  mantlePkg = inputs.mantle.packages.${pkgs.stdenv.hostPlatform.system}.mantle-bin;

  mantleRoot = "/var/lib/kiln-mantle";
  storePrefix = "/mantle/store";
  mantleStoreDir = "${mantleRoot}/store";
  mantleStateDir = "${mantleRoot}/state";
  # Dedicated state dir for the long-lived rust-cache daemon so its redb lock
  # never contends with `mantle build` / `mantle store` against `mantleStateDir`.
  mantleRustCacheStateDir = "${mantleRoot}/rust-cache-state";
  mantleRustCacheReceiptsDir = "${mantleRoot}/rust-cache-receipts";
  mantleWorkDir = "${mantleRoot}/work";

  mantleRustCacheRuntimeDirName = "mantle-rust-cache";
  mantleRustCacheRuntimeDir = "/run/${mantleRustCacheRuntimeDirName}";
  mantleRustCacheSocket = "${mantleRustCacheRuntimeDir}/daemon.sock";

  mantleBuildersFile = "/etc/kiln/mantle-builders.json";
  mantleCasPeersFile = "/etc/kiln/mantle-cas-peers.json";
  mantleProjectsFile = "/etc/kiln/mantle-projects.json";
  mantleRustCachePolicyFile = "/etc/kiln/mantle-rust-cache-policy.json";

  casPeers = [
    {
      host = "britton-desktop";
      address = "100.110.43.11";
      transport = "tailscale-only";
      cache_endpoint = "http://100.110.43.11:7780";
      role = "coordinator+builder";
      capabilities = [
        "x86_64-linux"
        "mantle-cas"
        "rust-cache"
        "kvm"
      ];
    }
    {
      host = "aspen3";
      address = "100.108.13.4";
      transport = "tailscale-only";
      cache_endpoint = "http://100.108.13.4:7780";
      role = "builder";
      capabilities = [
        "x86_64-linux"
        "mantle-cas"
        "rust-cache"
      ];
    }
    {
      host = "aspen1";
      address = "100.100.103.95";
      transport = "tailscale-only";
      cache_endpoint = "http://100.100.103.95:7780";
      role = "builder";
      capabilities = [
        "x86_64-linux"
        "mantle-cas"
        "rust-cache"
      ];
    }
  ];

  casPeersConfig = json.generate "kiln-mantle-cas-peers.json" {
    schema = "kiln.mantle-cas-peers.v1";
    transport = "tailscale-only";
    store_prefix = storePrefix;
    peers = casPeers;
  };

  buildersConfig = json.generate "kiln-mantle-builders.json" {
    schema = "kiln.mantle-builders.v1";
    builders = [
      {
        host = "britton-desktop";
        address = "100.110.43.11";
        role = "coordinator+builder";
      }
      {
        host = "aspen3";
        address = "100.108.13.4";
        role = "builder";
      }
      {
        host = "aspen1";
        address = "100.100.103.95";
        role = "builder";
      }
    ];
  };

  projectsConfig = json.generate "kiln-mantle-projects.json" {
    schema = "kiln.mantle-projects.v1";
    projects = [
      {
        name = "kiln";
        path = "${account.home}/git/OnixResearch/kiln";
      }
      {
        name = "bounded-exec";
        path = "${account.home}/git/OnixResearch/bounded-exec";
      }
      {
        name = "cap-root";
        path = "${account.home}/git/OnixResearch/cap-root";
      }
    ];
  };

  rustCachePolicyTemplate = json.generate "kiln-mantle-rust-cache-policy-template.json" {
    schema = "mantle-rustc-wrapper-policy-v1";
    policy_id = "kiln-fleet-local-v1";
    cache_mode = "local-read-write";
    failure_mode = "fail-open";
    socket_path = mantleRustCacheSocket;
    allowed_peer_uids = [ account.uid ];
    readable_roots = lib.sort builtins.lessThan [
      "${account.home}/git"
      "/nix/store"
    ];
    writable_roots = lib.sort builtins.lessThan [
      "/tmp"
      mantleWorkDir
    ];
    allowed_environment = lib.sort builtins.lessThan [
      "CARGO_CFG_TARGET_ARCH"
      "PATH"
    ];
    effects = {
      filesystem = "declared-roots";
      network = "deny";
      clock = "allow";
      randomness = "allow";
    };
    limits = {
      elapsed_millis = 300000;
      stdout_bytes = 1048576;
      stderr_bytes = 1048576;
      artifact_bytes = 8589934592;
    };
    max_request_bytes = 8388608;
    max_response_bytes = 8388608;
    max_concurrency = 8;
    sandbox_program = "${pkgs.bubblewrap}/bin/bwrap";
    sandbox_program_blake3 = "";
    result_sources = [ ];
    shared_trust_policy = null;
    publication = {
      enabled = false;
      source_id = null;
      signer_name = null;
      signing_key_path = null;
    };
    local_reads_enabled = true;
    local_writes_enabled = true;
    shared_reads_enabled = false;
    shared_writes_enabled = false;
    redact_environment_values = true;
  };

  # Bind the exact BLAKE3 identity of the pinned Bubblewrap binary at build time.
  rustCachePolicy =
    pkgs.runCommand "kiln-mantle-rust-cache-policy.json"
      {
        nativeBuildInputs = [
          pkgs.b3sum
          pkgs.jq
        ];
      }
      ''
        bwrap_b3="$(b3sum --no-names ${lib.escapeShellArg "${pkgs.bubblewrap}/bin/bwrap"})"
        jq --arg digest "$bwrap_b3" '.sandbox_program_blake3 = $digest' \
          ${rustCachePolicyTemplate} > "$out"
      '';
in
{
  assertions = [
    {
      assertion = storePrefix == "/mantle/store";
      message = "modules/mantle-fleet: storePrefix must equal \"/mantle/store\" for deterministic dual-host CAS equivalence.";
    }
    {
      assertion = casPeers != [ ];
      message = "modules/mantle-fleet: mantle-cas-peers.json must declare at least one Tailscale CAS peer.";
    }
    {
      assertion = builtins.all (
        peer: peer.host != "" && peer.address != "" && peer.cache_endpoint != "" && peer.capabilities != [ ]
      ) casPeers;
      message = "modules/mantle-fleet: every Mantle CAS peer must declare non-empty host, address, cache_endpoint, and capabilities.";
    }
  ];

  environment.systemPackages = [
    mantlePkg
    pkgs.bubblewrap
  ];

  environment.variables = {
    KILN_MANTLE_STORE = mantleStoreDir;
    KILN_MANTLE_STATE = mantleStateDir;
    KILN_MANTLE_STORE_PREFIX = storePrefix;
    KILN_MANTLE_BUILDERS_FILE = mantleBuildersFile;
    KILN_MANTLE_CAS_PEERS_FILE = mantleCasPeersFile;
    KILN_MANTLE_PROJECTS_FILE = mantleProjectsFile;
    KILN_MANTLE_RUST_CACHE_SOCKET = mantleRustCacheSocket;
  };

  environment.etc = {
    "kiln/mantle-builders.json".source = buildersConfig;
    "kiln/mantle-cas-peers.json".source = casPeersConfig;
    "kiln/mantle-projects.json".source = projectsConfig;
    "kiln/mantle-rust-cache-policy.json".source = rustCachePolicy;
  };

  systemd.tmpfiles.rules = [
    "d ${mantleRoot} 0755 ${fleet.user} ${account.group} -"
    "d ${mantleStoreDir} 0755 ${fleet.user} ${account.group} -"
    "d ${mantleStateDir} 0750 ${fleet.user} ${account.group} -"
    "d ${mantleRustCacheStateDir} 0750 ${fleet.user} ${account.group} -"
    "d ${mantleRustCacheReceiptsDir} 0750 ${fleet.user} ${account.group} -"
    "d ${mantleWorkDir} 0750 ${fleet.user} ${account.group} -"
    "d ${mantleRustCacheRuntimeDir} 0700 ${fleet.user} ${account.group} -"
  ];

  systemd.services.mantle-rust-cache = {
    description = "Mantle bounded Rust compiler cache daemon";
    after = [ "local-fs.target" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ rustCachePolicy ];
    serviceConfig = {
      Type = "simple";
      User = fleet.user;
      Group = account.group;
      RuntimeDirectory = mantleRustCacheRuntimeDirName;
      RuntimeDirectoryMode = "0700";
      ExecStart = lib.concatStringsSep " " [
        "${mantlePkg}/bin/mantle"
        "--state-dir ${mantleRustCacheStateDir}"
        "--store ${mantleStoreDir}"
        "rust-cache serve"
        "--policy ${rustCachePolicy}"
        "--receipt-dir ${mantleRustCacheReceiptsDir}"
      ];
      Restart = "on-failure";
      RestartSec = 5;
      TimeoutStopSec = 30;
      KillSignal = "SIGTERM";
      UMask = "0077";
      NoNewPrivileges = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      RestrictAddressFamilies = [ "AF_UNIX" ];
      ProtectSystem = "strict";
      ReadWritePaths = [
        mantleStoreDir
        mantleRustCacheStateDir
        mantleRustCacheReceiptsDir
        mantleWorkDir
        mantleRustCacheRuntimeDir
      ];
    };
  };
}
