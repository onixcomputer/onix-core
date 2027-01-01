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

  serviceUser = config.onix.mantleFleet.user;
  account = config.users.users.${serviceUser};
  mantlePkg = inputs.mantle.packages.${pkgs.stdenv.hostPlatform.system}.mantle-bin;
  mantleRustcWrapperPkg = inputs.mantle.packages.${pkgs.stdenv.hostPlatform.system}.rustc-wrapper;

  mantleRoot = "/var/lib/kiln-mantle";
  storePrefix = "/mantle/store";
  mantleStoreDir = "${mantleRoot}/store";
  mantleCasDir = "${mantleRoot}/cas";
  mantleBundlesDir = "${mantleRoot}/bundles";
  mantleStateDir = "${mantleRoot}/state";
  # Dedicated state dir for the long-lived rust-cache daemon so its redb lock
  # never contends with `mantle build` / `mantle store` against `mantleStateDir`.
  mantleRustCacheStateDir = "${mantleRoot}/rust-cache-state";
  mantleRustCacheReceiptsDir = "${mantleRoot}/rust-cache-receipts";
  # Dedicated state dir for the persistent incremental Nickel 1.18 eval daemon.
  mantleEvalStateDir = "${mantleRoot}/eval-daemon-state";
  mantlePkgsDir = "${mantleRoot}/mantlepkgs";
  mantleProfilesDir = "${mantleRoot}/profiles";
  mantleWorkDir = "${mantleRoot}/work";

  kilnShipRuntimeDir = "/run/kiln-ship";
  kilnShipActiveDir = "${kilnShipRuntimeDir}/active";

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
      address = "192.168.1.252";
      transport = "iroh-only";
      cache_endpoint = "iroh://28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398";
      iroh_port = 7781;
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
      address = "192.168.1.132";
      transport = "iroh-only";
      cache_endpoint = "iroh://0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71";
      iroh_port = 7781;
      role = "builder";
      capabilities = [
        "x86_64-linux"
        "mantle-cas"
        "rust-cache"
      ];
    }
    {
      host = "aspen1";
      address = "192.168.1.239";
      transport = "iroh-only";
      cache_endpoint = "iroh://9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4";
      iroh_port = 7781;
      role = "builder";
      capabilities = [
        "x86_64-linux"
        "mantle-cas"
        "rust-cache"
      ];
    }
    {
      host = "aspen2";
      address = "192.168.1.130";
      transport = "iroh-only";
      cache_endpoint = "iroh://666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17";
      iroh_port = 7781;
      role = "builder";
      capabilities = [
        "x86_64-linux"
        "mantle-cas"
        "rust-cache"
      ];
    }
    {
      host = "britton-mac-pro";
      address = "192.168.1.52";
      transport = "iroh-only";
      cache_endpoint = "iroh://3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47";
      iroh_port = 7781;
      role = "builder";
      capabilities = [
        "aarch64-linux"
        "mantle-cas"
        "rust-cache"
      ];
    }
  ];

  casPeersConfig = json.generate "kiln-mantle-cas-peers.json" {
    schema = "kiln.mantle-cas-peers.v1";
    transport = "iroh-only";
    store_prefix = storePrefix;
    peers = casPeers;
  };

  builders = [
    {
      host = "britton-desktop";
      address = "192.168.1.252";
      role = "coordinator+builder";
    }
    {
      host = "aspen3";
      address = "192.168.1.132";
      role = "builder";
    }
    {
      host = "aspen1";
      address = "192.168.1.239";
      role = "builder";
    }
    {
      host = "aspen2";
      address = "192.168.1.130";
      role = "builder";
    }
    {
      host = "britton-mac-pro";
      address = "192.168.1.52";
      role = "builder";
    }
  ];

  isCgnatIpv4 =
    addr:
    builtins.match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}$" addr
    != null;

  isRfc1918Ipv4 =
    addr:
    !(isCgnatIpv4 addr)
    && addr != "0.0.0.0"
    && (
      builtins.match "^192\\.168\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" addr
      != null
      ||
        builtins.match "^10\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" addr
        != null
      ||
        builtins.match "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" addr
        != null
    );

  buildersConfig = json.generate "kiln-mantle-builders.json" {
    schema = "kiln.mantle-builders.v1";
    inherit builders;
  };

  projectsConfig = json.generate "kiln-mantle-projects.json" {
    schema = "kiln.mantle-projects.v1";
    projects = [
      {
        name = "kiln";
        path = "${account.home}/git/OnixResearch/kiln";
      }
      {
        name = "mantle";
        path = "${account.home}/git/OnixResearch/mantle";
      }
      {
        name = "aspen";
        path = "${account.home}/git/OnixResearch/aspen";
      }
      {
        name = "onix-core";
        path = "${account.home}/git/onix-core";
      }
      {
        name = "cairn";
        path = "${account.home}/git/OnixResearch/cairn";
      }
      {
        name = "onixos";
        path = "${account.home}/git/OnixResearch/onixos";
      }
      {
        name = "lattice";
        path = "${account.home}/git/OnixResearch/lattice";
      }
      {
        name = "octet";
        path = "${account.home}/git/OnixResearch/octet";
      }
      {
        name = "vein";
        path = "${account.home}/git/OnixResearch/vein";
      }
      {
        name = "mneme";
        path = "${account.home}/git/OnixResearch/mneme";
      }
      {
        name = "mneme-core";
        path = "${account.home}/git/OnixResearch/mneme-core";
      }
      {
        name = "noble-lang";
        path = "${account.home}/git/OnixResearch/noble-lang";
      }
      {
        name = "valence";
        path = "${account.home}/git/OnixResearch/valence";
      }
      {
        name = "kamacite";
        path = "${account.home}/git/OnixResearch/kamacite";
      }
      {
        name = "basalt";
        path = "${account.home}/git/OnixResearch/basalt";
      }
      {
        name = "ucan";
        path = "${account.home}/git/OnixResearch/ucan";
      }
      {
        name = "chaoscontrol";
        path = "${account.home}/git/OnixResearch/chaoscontrol";
      }
      {
        name = "trellis";
        path = "${account.home}/git/OnixResearch/trellis";
      }
      {
        name = "kiln-cockpit-gui";
        path = "${account.home}/git/OnixResearch/kiln-cockpit-gui";
      }
      {
        name = "onix-mesh";
        path = "${account.home}/git/OnixResearch/onix-mesh";
      }
      {
        name = "onix-darwin";
        path = "${account.home}/git/OnixResearch/onix-darwin";
      }
      {
        name = "rsi-lab";
        path = "${account.home}/git/OnixResearch/rsi-lab";
      }
      {
        name = "compiler-lab";
        path = "${account.home}/git/OnixResearch/compiler-lab";
      }
      {
        name = "inference-lab";
        path = "${account.home}/git/OnixResearch/inference-lab";
      }
      {
        name = "bounded-exec";
        path = "${account.home}/git/OnixResearch/bounded-exec";
      }
      {
        name = "cap-root";
        path = "${account.home}/git/OnixResearch/cap-root";
      }
      {
        name = "choregraph";
        path = "${account.home}/git/OnixResearch/choregraph";
      }
      {
        name = "campaign";
        path = "${account.home}/git/OnixResearch/campaign";
      }
    ];
  };

  sharedRustCacheEndpoint = "http://${casHttpCfg.bindAddress}:${toString casHttpCfg.port}";
  sharedTrustedKeys = lib.sort (a: b: a.signer_name < b.signer_name) (
    map (peer: {
      signer_name = peer.host;
      verifier_key_hex = lib.removePrefix "iroh://" peer.cache_endpoint;
    }) casPeers
  );

  rustCachePolicyTemplate = json.generate "kiln-mantle-rust-cache-policy-template.json" {
    schema = "mantle-rustc-wrapper-policy-v1";
    policy_id = "kiln-fleet-local-v1";
    cache_mode = if casHttpCfg.enable then "shared-read-write" else "local-read-write";
    failure_mode = "fail-open";
    synthesize_cargo_contracts = true;
    socket_path = mantleRustCacheSocket;
    allowed_peer_uids = config.onix.mantleFleet.allowedPeerUids;
    readable_roots = lib.sort builtins.lessThan [
      "${account.home}/.cargo"
      "${account.home}/.cargo-target"
      "${account.home}/.local/state/worktrees"
      "${account.home}/.rustup"
      "${account.home}/git"
      "/mantle/store"
      "/nix/store"
      "/tmp"
    ];
    writable_roots = lib.sort builtins.lessThan [
      "${account.home}/.cargo-target"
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
    result_sources = lib.optionals casHttpCfg.enable [
      {
        priority = 1;
        source_id = "";
        kind = "http";
        endpoint = sharedRustCacheEndpoint;
      }
    ];
    shared_trust_policy =
      if casHttpCfg.enable then
        {
          schema = "mantle-shared-rust-unit-trust-policy-v1";
          policy_id = "aspen-fleet-rust-trust-v1";
          accepted_producer_policy_ids = [ "kiln-fleet-local-v1" ];
          trusted_keys = sharedTrustedKeys;
        }
      else
        null;
    publication =
      if casHttpCfg.enable then
        {
          enabled = true;
          source_id = "";
          signer_name = config.networking.hostName;
          signing_key_path = "${mantleCasDir}/iroh-secret.key";
        }
      else
        {
          enabled = false;
          source_id = null;
          signer_name = null;
          signing_key_path = null;
        };
    local_reads_enabled = true;
    local_writes_enabled = true;
    shared_reads_enabled = casHttpCfg.enable;
    shared_writes_enabled = casHttpCfg.enable;
    redact_environment_values = true;
  };

  # Bind the exact BLAKE3 identity of the pinned Bubblewrap binary (and shared
  # HTTP CAS source_id when casHttp is enabled) at build time.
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
        ${
          if casHttpCfg.enable then
            ''
              source_b3="$(printf 'mantle.shared-rust.source.v1\0%s/' ${lib.escapeShellArg sharedRustCacheEndpoint} | b3sum --no-names)"
              source_id="mantle-rust-source://blake3/$source_b3"
              jq --arg digest "$bwrap_b3" --arg sid "$source_id" \
                '.sandbox_program_blake3 = $digest | .result_sources[0].source_id = $sid | .publication.source_id = $sid' \
                ${rustCachePolicyTemplate} > "$out"
            ''
          else
            ''
              jq --arg digest "$bwrap_b3" '.sandbox_program_blake3 = $digest' \
                ${rustCachePolicyTemplate} > "$out"
            ''
        }
      '';
  casPeersByHost = builtins.listToAttrs (
    map (peer: {
      name = peer.host;
      value = peer.address;
    }) casPeers
  );
  defaultCasIrohBindAddress = casPeersByHost.${config.networking.hostName} or "127.0.0.1";
  casHttpCfg = config.onix.mantleFleet.casHttp;
  evalDaemonCfg = config.onix.mantleFleet.evalDaemon;

  mantleCasKeygenScript = pkgs.writeText "mantle-cas-keygen.nu" ''
    #!${pkgs.nushell}/bin/nu
    # Pure-Nushell atomic Ed25519 Iroh secret key bootstrap for mantle-cas-keygen.service.
    # Runs under systemd UMask=0077 so the newly created temp file and final key have mode 0600.
    def main []: nothing -> nothing {
      let cas_dir = "${mantleCasDir}"
      let key_path = "${mantleCasDir}/iroh-secret.key"

      if not ($cas_dir | path exists) {
        mkdir $cas_dir
      }
      if ($key_path | path exists) {
        return
      }

      let hex = (random binary 32 | encode hex | str lowercase)
      if ($hex | str length) != 64 {
        print -e "mantle-cas-keygen: generated key hex length != 64"
        exit 1
      }
      let tmp_path = ($cas_dir | path join $".iroh-secret.key.($nu.pid).(random chars --length 8).tmp")
      $"($hex)\n" | save --raw --force $tmp_path
      try {
        mv --no-clobber $tmp_path $key_path
      } catch { |err|
        if ($tmp_path | path exists) {
          rm --force $tmp_path
        }
        if not ($key_path | path exists) {
          print -e $"mantle-cas-keygen: failed to persist ($key_path): ($err.msg)"
          exit 1
        }
      }
      if ($tmp_path | path exists) {
        rm --force $tmp_path
      }
    }
  '';

  kilnShipSmoke = pkgs.writeShellApplication {
    name = "kiln-ship-smoke";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      health_url="http://${casHttpCfg.bindAddress}:${toString casHttpCfg.port}/v1/cas/health"
      bundles_dir=${lib.escapeShellArg mantleBundlesDir}
      cas_dir=${lib.escapeShellArg mantleCasDir}
      peers_file=${lib.escapeShellArg mantleCasPeersFile}

      test -d "$bundles_dir" || { echo "FAIL kiln-ship-smoke missing bundles dir: $bundles_dir" >&2; exit 1; }
      test -d "$cas_dir" || { echo "FAIL kiln-ship-smoke missing cas dir: $cas_dir" >&2; exit 1; }
      test -f "$peers_file" || { echo "FAIL kiln-ship-smoke missing peers file: $peers_file" >&2; exit 1; }
      jq -e '.schema == "kiln.mantle-cas-peers.v1" and (.peers | length > 0)' "$peers_file" >/dev/null \
        || { echo "FAIL kiln-ship-smoke invalid peers file: $peers_file" >&2; exit 1; }

      curl -fsS --max-time 5 "$health_url" >/dev/null \
        || { echo "FAIL kiln-ship-smoke cas-http health probe failed: $health_url" >&2; exit 1; }

      echo "OK   kiln-ship-smoke cas-http + bundles ready"
    '';
  };
in
{
  options.onix.mantleFleet = {
    user = lib.mkOption {
      type = lib.types.str;
      default = fleet.user;
      description = "System or operator account owning Mantle state directories and running `mantle-rust-cache` / `mantle-cas-http`.";
    };

    allowedPeerUids = lib.mkOption {
      type = lib.types.listOf lib.types.int;
      default = [ account.uid ];
      description = "Numeric Unix UIDs allowed to connect to the local `mantle-rust-cache` Unix-domain socket.";
    };

    casHttp = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Enable the Tailscale-only `mantle-cas-http.service` listener serving
          BLAKE3-verified CAS objects via `mantle rust-cache cas-serve`.
          Defaults to true; binds strictly to Tailscale CGNAT (`100.*`) or
          loopback (`127.0.0.1`).
        '';
      };

      bindAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = ''
          Loopback (`127.0.0.1`) IPv4 address for local `mantle-cas-http.service`
          HTTP health/metrics/CLI access. Remote peer traffic uses Ed25519-pinned
          Iroh QUIC on `irohBindAddress:irohPort`.
        '';
      };

      irohBindAddress = lib.mkOption {
        type = lib.types.str;
        default = defaultCasIrohBindAddress;
        description = ''
          Tailscale CGNAT (`100.*`) or loopback (`127.0.0.1`) IPv4 address for
          the Ed25519-pinned Iroh QUIC `/onix/mantle-cas/1` listener.
        '';
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 7780;
        description = "Loopback TCP port for local `mantle-cas-http.service` health/metrics/CLI.";
      };

      irohPort = lib.mkOption {
        type = lib.types.port;
        default = 7781;
        description = "UDP port for `mantle-cas-http.service` Iroh QUIC `/onix/mantle-cas/1` listener (opened only on `tailscale0`).";
      };
    };

    evalDaemon = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable the persistent loopback incremental Nickel 1.18 evaluation daemon (`mantle-eval-daemon.service`).";
      };

      bindAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Loopback IPv4 bind address (`127.0.0.1`) for `mantle-eval-daemon.service`.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 7782;
        description = "Loopback TCP port for `mantle-eval-daemon.service`.";
      };

      maxSessions = lib.mkOption {
        type = lib.types.ints.between 1 1024;
        default = 256;
        description = "Maximum warm incremental Nickel evaluation sessions retained in memory (1..=1024, LRU eviction).";
      };
    };
  };

  config = {
    assertions = [
      {
        assertion = storePrefix == "/mantle/store";
        message = "modules/mantle-fleet: storePrefix must equal \"/mantle/store\" for deterministic dual-host CAS equivalence.";
      }
      {
        assertion = casPeers != [ ];
        message = "modules/mantle-fleet: mantle-cas-peers.json must declare at least one direct-LAN Iroh CAS peer.";
      }
      {
        assertion = builtins.all (
          peer:
          peer.host != ""
          && isRfc1918Ipv4 peer.address
          && peer.cache_endpoint != ""
          && peer.capabilities != [ ]
        ) casPeers;
        message = "modules/mantle-fleet: every Mantle CAS peer must declare a strict RFC1918 direct-LAN IPv4 address (zero Tailscale CGNAT 100.64.0.0/10) and non-empty host, cache_endpoint, and capabilities.";
      }
      {
        assertion = builtins.all (builder: builder.host != "" && isRfc1918Ipv4 builder.address) builders;
        message = "modules/mantle-fleet: every Mantle builder must declare a strict RFC1918 direct-LAN IPv4 address (zero Tailscale CGNAT 100.64.0.0/10).";
      }
      {
        assertion =
          !casHttpCfg.enable
          || (
            (casHttpCfg.bindAddress == "127.0.0.1" || isRfc1918Ipv4 casHttpCfg.bindAddress)
            && !(isCgnatIpv4 casHttpCfg.bindAddress)
            && casHttpCfg.bindAddress != "0.0.0.0"
          );
        message = "modules/mantle-fleet: onix.mantleFleet.casHttp.bindAddress must be 127.0.0.1 or strict RFC1918 LAN IPv4 when casHttp.enable is true (Tailscale CGNAT 100.64.0.0/10 and 0.0.0.0 are forbidden).";
      }
      {
        assertion =
          !casHttpCfg.enable
          || (
            (casHttpCfg.irohBindAddress == "127.0.0.1" || isRfc1918Ipv4 casHttpCfg.irohBindAddress)
            && !(isCgnatIpv4 casHttpCfg.irohBindAddress)
            && casHttpCfg.irohBindAddress != "0.0.0.0"
          );
        message = "modules/mantle-fleet: onix.mantleFleet.casHttp.irohBindAddress must be strict RFC1918 LAN IPv4 or 127.0.0.1 (Tailscale CGNAT 100.64.0.0/10 and 0.0.0.0 are forbidden).";
      }
      {
        assertion = !evalDaemonCfg.enable || evalDaemonCfg.bindAddress == "127.0.0.1";
        message = "modules/mantle-fleet: onix.mantleFleet.evalDaemon.bindAddress must be strict loopback 127.0.0.1.";
      }
    ];

    environment.systemPackages = [
      mantlePkg
      mantleRustcWrapperPkg
      pkgs.bubblewrap
      kilnShipSmoke
    ];

    environment.variables = {
      KILN_MANTLE_STORE = mantleStoreDir;
      KILN_MANTLE_STATE = mantleStateDir;
      KILN_MANTLE_STORE_PREFIX = storePrefix;
      KILN_MANTLE_BUILDERS_FILE = mantleBuildersFile;
      KILN_MANTLE_CAS_PEERS_FILE = mantleCasPeersFile;
      KILN_MANTLE_PROJECTS_FILE = mantleProjectsFile;
      KILN_MANTLE_RUST_CACHE_SOCKET = mantleRustCacheSocket;
      MANTLE_RUST_CACHE_POLICY = "${rustCachePolicy}";
      KILN_SHIP_BUNDLE_DIR = mantleBundlesDir;
      KILN_SHIP_ACTIVE_DIR = kilnShipActiveDir;
    }
    // lib.optionalAttrs evalDaemonCfg.enable {
      KILN_MANTLE_EVAL_DAEMON = "${evalDaemonCfg.bindAddress}:${toString evalDaemonCfg.port}";
    };

    environment.etc = {
      "kiln/mantle-builders.json".source = buildersConfig;
      "kiln/mantle-cas-peers.json".source = casPeersConfig;
      "kiln/mantle-projects.json".source = projectsConfig;
      "kiln/mantle-rust-cache-policy.json".source = rustCachePolicy;
    };

    networking.firewall.interfaces.${
      fleet.lanInterfaces.${config.networking.hostName} or "tailscale0"
    }.allowedUDPPorts =
      lib.mkIf casHttpCfg.enable [
        casHttpCfg.irohPort
      ];

    systemd.tmpfiles.rules = [
      "d ${mantleRoot} 0755 ${serviceUser} ${account.group} -"
      "d ${mantleStoreDir} 0755 ${serviceUser} ${account.group} -"
      "d ${mantleCasDir} 0755 ${serviceUser} ${account.group} -"
      "d ${mantleBundlesDir} 0755 ${serviceUser} ${account.group} -"
      "d ${mantleStateDir} 0750 ${serviceUser} ${account.group} -"
      "d ${mantleRustCacheStateDir} 0750 ${serviceUser} ${account.group} -"
      "d ${mantleRustCacheReceiptsDir} 0750 ${serviceUser} ${account.group} -"
      "d ${mantleEvalStateDir} 0750 ${serviceUser} ${account.group} -"
      "d ${mantlePkgsDir} 0755 ${serviceUser} ${account.group} -"
      "d ${mantleProfilesDir} 0755 ${serviceUser} ${account.group} -"
      "d ${mantleWorkDir} 0750 ${serviceUser} ${account.group} -"
      "d ${mantleRustCacheRuntimeDir} 0700 ${serviceUser} ${account.group} -"
      "d ${kilnShipRuntimeDir} 0755 ${serviceUser} ${account.group} -"
    ];

    systemd.services.mantle-cas-keygen = lib.mkIf casHttpCfg.enable {
      description = "Mantle atomic Ed25519 Iroh secret key bootstrap";
      after = [ "local-fs.target" ];
      before = [
        "mantle-cas-http.service"
        "mantle-rust-cache.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = serviceUser;
        Group = account.group;
        ExecStart = "${pkgs.nushell}/bin/nu --no-config-file ${mantleCasKeygenScript}";
        UMask = "0077";
        NoNewPrivileges = true;
        PrivateTmp = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        ProtectSystem = "strict";
        ReadWritePaths = [
          mantleCasDir
        ];
      };
    };

    systemd.services.mantle-rust-cache = {
      description = "Mantle bounded Rust compiler cache daemon";
      requires = lib.optionals casHttpCfg.enable [
        "mantle-cas-keygen.service"
      ];
      after =
        [ "local-fs.target" ]
        ++ lib.optionals casHttpCfg.enable [
          "mantle-cas-keygen.service"
          "mantle-cas-http.service"
        ];
      wants = lib.optionals casHttpCfg.enable [
        "mantle-cas-http.service"
      ];
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ rustCachePolicy ];
      environment = {
        MANTLE_CAS_UCAN_TOKEN_FILE = "/run/mantle-ca/cas-put.ucan";
        MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH = "1";
        MANTLE_COMPILE_SLOT_FAIRNESS = "fewest-held";
      };
      serviceConfig =
        {
          Type = "simple";
          User = serviceUser;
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
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_NETLINK"
          ];
          ProtectSystem = "strict";
          InaccessiblePaths = [
            mantleCasDir
          ];
          ReadWritePaths = [
            mantleStoreDir
            mantleRustCacheStateDir
            mantleRustCacheReceiptsDir
            mantleWorkDir
            mantleRustCacheRuntimeDir
            "-/tmp"
            "-${account.home}/.cargo-target"
          ];
        }
        // lib.optionalAttrs casHttpCfg.enable {
          LoadCredential = [
            "iroh-secret-key:${mantleCasDir}/iroh-secret.key"
          ];
        };
    };

    systemd.services.mantle-cas-http = lib.mkIf casHttpCfg.enable {
      description = "Mantle zero-Tailscale Iroh QUIC + loopback HTTP CAS service";
      requires = [
        "mantle-cas-keygen.service"
      ];
      after = [
        "local-fs.target"
        "mantle-cas-keygen.service"
        "network-online.target"
      ];
      wants = [
        "network-online.target"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "simple";
        User = serviceUser;
        Group = account.group;
        ExecStart = lib.concatStringsSep " " [
          "${mantlePkg}/bin/mantle"
          "rust-cache cas-serve"
          "--bind ${casHttpCfg.bindAddress}:${toString casHttpCfg.port}"
          "--store ${mantleCasDir}"
          "--iroh-bind ${casHttpCfg.irohBindAddress}:${toString casHttpCfg.irohPort}"
          "--iroh-secret-key ${mantleCasDir}/iroh-secret.key"
          "--peers ${casPeersConfig}"
          "--host ${config.networking.hostName}"
        ];
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 30;
        KillSignal = "SIGTERM";
        UMask = "0077";
        NoNewPrivileges = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
        ];
        ProtectSystem = "strict";
        ReadWritePaths = [
          mantleCasDir
        ];
      };
    };

    systemd.services.mantle-eval-daemon = lib.mkIf evalDaemonCfg.enable {
      description = "Mantle persistent loopback incremental Nickel 1.18 evaluation daemon";
      after = [ "local-fs.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "simple";
        User = serviceUser;
        Group = account.group;
        ExecStart = lib.concatStringsSep " " [
          "${mantlePkg}/bin/mantle"
          "--state-dir ${mantleEvalStateDir}"
          "--store ${mantleStoreDir}"
          "eval-daemon serve"
          "--listen ${evalDaemonCfg.bindAddress}:${toString evalDaemonCfg.port}"
          "--max-sessions ${toString evalDaemonCfg.maxSessions}"
        ];
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 15;
        KillSignal = "SIGTERM";
        UMask = "0077";
        NoNewPrivileges = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        IPAddressAllow = [ "localhost" ];
        IPAddressDeny = [ "any" ];
        RestrictAddressFamilies = [ "AF_INET" ];
        ProtectSystem = "strict";
        ReadWritePaths = [
          mantleEvalStateDir
          mantleStoreDir
        ];
      };
    };
  };
}
