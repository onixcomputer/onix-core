# Zero-Trust P2P Nix/Mantle Builder Pool Clan Service Module
#
# Adapts fzakaria/potluck's dynamic build-hook + builders-use-substitutes = true +
# systemd cgroup lending caps (CPUQuota / MemoryMax) with Mantle/Kiln zero-trust
# store admission (quorum / trusted-fleet / replay-verified) and fail-closed assertions.
#
# Binary resolution order:
#   1. Explicit `hookBinary` when overridden from schema default.
#   2. Explicit Nix `package` option (if set) -> `${package}/bin/mantle-p2p-hook`.
#   3. `inputs.mantle.packages.<system>.mantle-p2p-hook` (when exported after
#      bumping `flake.nix` `inputs.mantle` to a Wave 15+ revision).
#   4. Schema default `/run/current-system/sw/bin/mantle-p2p-hook` (provided via
#      `modules/mantle-fleet`'s `inputs.mantle.packages.<system>.mantle-bin` once
#      `inputs.mantle` includes the `mantle-p2p-hook` workspace binary).
#   5. When `daemonBinary` is `/run/current-system/sw/bin/kiln`, auto-resolve to
#      `${inputs.kiln-fleet.packages.<system>.kiln}/bin/kiln` and install the
#      collision-free single-binary `kiln` CLI shim into `systemPackages`.
{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };

  serviceName = "p2p-builder-pool";
  percentPerCpu = 100;
  restartDelay = "5s";
in
{
  _class = "clan.service";

  manifest = {
    name = serviceName;
    description = "Zero-Trust P2P Nix/Mantle remote builder pool over relay-first Iroh QUIC";
    readme = "Pools fleet machines via dynamic Nix build-hook, cgroup-capped lending, and N-of-M quorum admission";
    categories = [
      "Build"
      "Networking"
    ];
  };

  roles.peer = {
    description = "Fleet host participating in the zero-trust P2P Nix/Mantle builder pool";
    interface = mkSettings.mkInterface schema.peer;

    perInstance =
      { extendSettings, ... }:
      {
        nixosModule =
          {
            config,
            inputs ? null,
            lib,
            pkgs,
            ...
          }:
          let
            ms = import ../../lib/mk-settings.nix { inherit lib; };
            cfg = extendSettings (ms.mkDefaults schema.peer);
            pkgOpt = config.services.p2p-builder-pool.package;

            mantlePackages =
              if inputs != null && inputs ? mantle && inputs.mantle ? packages then
                inputs.mantle.packages.${pkgs.stdenv.hostPlatform.system} or { }
              else
                { };

            kilnPackages =
              if inputs != null && inputs ? kiln-fleet && inputs.kiln-fleet ? packages then
                inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system} or { }
              else
                { };

            resolvedPackage =
              if pkgOpt != null then
                pkgOpt
              else if mantlePackages ? mantle-p2p-hook then
                mantlePackages.mantle-p2p-hook
              else
                null;

            resolvedMantlePackage =
              if mantlePackages ? mantle-bin then
                mantlePackages.mantle-bin
              else
                null;

            resolvedMantleBin =
              if cfg.mantleBinary != null then
                cfg.mantleBinary
              else if resolvedMantlePackage != null then
                "${resolvedMantlePackage}/bin/mantle"
              else
                null;

            resolvedKilnPackage =
              if kilnPackages ? kiln then
                kilnPackages.kiln
              else if kilnPackages ? kiln-cli then
                kilnPackages.kiln-cli
              else if kilnPackages ? default then
                kilnPackages.default
              else
                null;

            hookBin =
              if cfg.hookBinary != schema.peer.hookBinary.default then
                cfg.hookBinary
              else if resolvedPackage != null then
                "${resolvedPackage}/bin/mantle-p2p-hook"
              else
                cfg.hookBinary;

            requestedDaemonBin =
              if cfg.daemonBinary != null then
                cfg.daemonBinary
              else
                hookBin;

            isKilnDaemon = baseNameOf requestedDaemonBin == "kiln";

            daemonBin =
              if
                cfg.daemonBinary == "/run/current-system/sw/bin/kiln" && resolvedKilnPackage != null
              then
                "${resolvedKilnPackage}/bin/kiln"
              else
                requestedDaemonBin;

            # Byte-identical to modules/kiln-factory/default.nix's kilnCliShim so
            # buildEnv deduplicates cleanly on britton-desktop while providing
            # `/run/current-system/sw/bin/kiln` on hosts without kiln-factory.
            kilnCliShim =
              if isKilnDaemon && resolvedKilnPackage != null then
                pkgs.writeShellScriptBin "kiln" ''
                  exec ${resolvedKilnPackage}/bin/kiln "$@"
                ''
              else
                null;

            daemonPrefix =
              if isKilnDaemon then
                [
                  daemonBin
                  "pool"
                  "daemon"
                  "--socket=${cfg.socketPath}"
                ]
              else
                [
                  daemonBin
                  "--socket=${cfg.socketPath}"
                  "daemon"
                ];

            flag = name: value: lib.optionals (value != null) [ "--${name}=${toString value}" ];

            hookArgs =
              [
                hookBin
                "--socket=${cfg.socketPath}"
                "hook"
                "--prefer=${cfg.prefer}"
                "--admission-mode=${cfg.admissionMode}"
                "--quorum-min-builders=${toString cfg.quorumMinBuilders}"
              ]
              ++ lib.concatMap (k: [ "--trusted-builder-key=${k}" ]) cfg.trustedBuilderKeys;

            kilnDaemonFlags = lib.optionals isKilnDaemon (
              [
                "--listen-port=${toString cfg.listenPort}"
                "--peer-port=${toString cfg.peerPort}"
              ]
              ++ flag "iroh-secret-key" cfg.irohSecretKey
              ++ [
                "--executor=${cfg.executor}"
              ]
              ++ flag "mantle-bin" resolvedMantleBin
            );

            daemonArgs =
              daemonPrefix
              ++ [
                "--group=${cfg.group}"
                "--admission-mode=${cfg.admissionMode}"
                "--quorum-min-builders=${toString cfg.quorumMinBuilders}"
              ]
              ++ flag "relay" cfg.relay
              ++ flag "peers-file" cfg.peersFile
              ++ kilnDaemonFlags
              ++ lib.concatMap (k: [ "--trusted-builder-key=${k}" ]) cfg.trustedBuilderKeys
              ++ lib.optionals cfg.lendEnable [
                "--lend"
                "--cpus=${toString cfg.lendCpus}"
                "--memory=${cfg.lendMemory}"
                "--jobs=${toString cfg.lendJobs}"
              ];
          in
          {
            options.services.p2p-builder-pool.package = lib.mkOption {
              type = lib.types.nullOr lib.types.package;
              default = null;
              description = "Optional package providing bin/mantle-p2p-hook (auto-discovers inputs.mantle.packages.<system>.mantle-p2p-hook when exported; otherwise falls back to hookBinary)";
            };

            config = {
              assertions = [
                {
                  assertion = lib.hasPrefix "/" hookBin;
                  message = "${serviceName}: hookBinary must resolve to an absolute path";
                }
                {
                  assertion = cfg.daemonBinary == null || lib.hasPrefix "/" cfg.daemonBinary;
                  message = "${serviceName}: daemonBinary must be an absolute path when set";
                }
                {
                  assertion =
                    cfg.peersFile == null
                    || (lib.hasPrefix "/" cfg.peersFile && !(lib.hasInfix ".." cfg.peersFile));
                  message = "${serviceName}: peersFile must be a clean absolute path without '..' when set";
                }
                {
                  assertion = cfg.listenPort >= 1 && cfg.listenPort <= 65535;
                  message = "${serviceName}: listenPort must be in 1..=65535";
                }
                {
                  assertion = cfg.peerPort >= 1 && cfg.peerPort <= 65535;
                  message = "${serviceName}: peerPort must be in 1..=65535";
                }
                {
                  assertion =
                    cfg.irohSecretKey == null
                    || (lib.hasPrefix "/" cfg.irohSecretKey && !(lib.hasInfix ".." cfg.irohSecretKey));
                  message = "${serviceName}: irohSecretKey must be a clean absolute path without '..' when set";
                }
                {
                  assertion =
                    cfg.mantleBinary == null
                    || (lib.hasPrefix "/" cfg.mantleBinary && !(lib.hasInfix ".." cfg.mantleBinary));
                  message = "${serviceName}: mantleBinary must be a clean absolute path without '..' when set";
                }
                {
                  assertion = lib.all (arg: builtins.match ".*[ \t\r\n'\"].*" arg == null) hookArgs;
                  message = "${serviceName}: build-hook arguments must not contain whitespace or quotes";
                }
                {
                  assertion = cfg.admissionMode != "quorum" || cfg.quorumMinBuilders >= 2;
                  message = "${serviceName}: admissionMode='quorum' requires quorumMinBuilders >= 2 (fail-closed zero-trust boundary)";
                }
                {
                  assertion = cfg.admissionMode != "trusted-fleet" || (builtins.length cfg.trustedBuilderKeys) > 0;
                  message = "${serviceName}: admissionMode='trusted-fleet' requires at least one explicit trustedBuilderKeys entry";
                }
                {
                  assertion = !cfg.lendEnable || (cfg.lendCpus >= 1 && cfg.lendCpus <= 256);
                  message = "${serviceName}: lendCpus must be in 1..=256 when lending is enabled";
                }
                {
                  assertion = !cfg.lendEnable || (cfg.lendJobs >= 1 && cfg.lendJobs <= cfg.lendCpus);
                  message = "${serviceName}: lendJobs must be in 1..=lendCpus when lending is enabled";
                }
              ];

              environment.systemPackages =
                lib.optional (resolvedPackage != null) resolvedPackage
                ++ lib.optional (kilnCliShim != null) kilnCliShim;

              networking.firewall.allowedUDPPorts = lib.mkIf cfg.openFirewall [ cfg.listenPort ];

              # Dynamic Nix build-hook + mandatory remote substitute fetching
              # (cuts closure upload volume from hundreds of MB to <1 MB).
              # Nix parses `build-hook` as whitespace-delimited tokens (not a shell
              # command), so join verified whitespace-free args without shell quotes.
              nix.settings = {
                build-hook = lib.concatStringsSep " " hookArgs;
                builders-use-substitutes = lib.mkDefault true;
              };

              systemd.services."${serviceName}" = {
                description = "Zero-Trust P2P Nix/Mantle Builder Pool Daemon";
                wantedBy = [ "multi-user.target" ];
                wants = [ "network-online.target" ];
                after = [
                  "network-online.target"
                  "mantle-cas-http.service"
                ];
                path =
                  [
                    config.nix.package
                    pkgs.bubblewrap
                    pkgs.coreutils
                  ]
                  ++ lib.optional (resolvedMantlePackage != null) resolvedMantlePackage;
                environment = {
                  SNIX_BUILD_BWRAP = "${pkgs.bubblewrap}/bin/bwrap";
                };

                serviceConfig =
                  {
                    ExecStart = lib.escapeShellArgs daemonArgs;
                    StateDirectory = serviceName;
                    StateDirectoryMode = "0700";
                    RuntimeDirectory = serviceName;
                    RuntimeDirectoryMode = "0750";
                    Group = cfg.group;
                    Restart = "always";
                    RestartSec = restartDelay;
                    NoNewPrivileges = true;
                    PrivateTmp = true;
                  }
                  # Zero-container cgroup lending caps: builds run inside this service,
                  # so systemd CPUQuota and MemoryMax enforce host protection natively.
                  // lib.optionalAttrs cfg.lendEnable {
                    CPUQuota = "${toString (cfg.lendCpus * percentPerCpu)}%";
                    MemoryMax = cfg.lendMemory;
                  };
              };
            };
          };
      };
  };
}
