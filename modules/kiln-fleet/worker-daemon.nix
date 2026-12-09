# Declarative host wiring for the continuous `kiln-web-service worker-daemon`
# (self-CI runner) beside `kiln-web-service` on britton-desktop.
#
# Forward-compatible with Track 2 (`inputs.kiln-fleet.nixosModules.worker-daemon`):
# when the pinned `inputs.kiln-fleet` exposes `nixosModules.worker-daemon`, this
# module imports and configures `services.kiln.workerDaemon`; otherwise it runs
# an equivalent hardened `kiln-worker-daemon.service` directly from the
# Mantle-seeded `kiln-web-service` bundle.
{
  config,
  inputs,
  lib,
  pkgs,
  utils,
  ...
}:
let
  fleet = import ./lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  cfg = config.onix.kilnFleet.workerDaemon;
  hasUpstreamWorkerDaemon = inputs.kiln-fleet.nixosModules ? worker-daemon;

  kilnPackages = inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system};
  kilnWebService = kilnPackages.web-service;

  ownerUser = fleet.user;
  ownerGroup = config.users.users.${ownerUser}.group;
  ownerHome = config.users.users.${ownerUser}.home;
  configDir = "${ownerHome}/.config/kiln/web-service";
  workDir = "${ownerHome}/git/.kiln-web-service";

  isLowerHex64 = s: builtins.match "[0-9a-f]{64}" s != null;
  isOwnerRepo = s: builtins.match "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+" s != null;

  shadowCfg = cfg.shadowPublication;
  workerArgs = [
    "worker-daemon"
    "--profile"
    cfg.profilePath
    "--identity"
    cfg.identity
    "--poll-ms"
    (toString cfg.pollMs)
  ]
  ++ lib.optionals (cfg.maxJobs != null) [
    "--max-jobs"
    (toString cfg.maxJobs)
  ]
  ++ lib.optionals shadowCfg.enable (
    [
      "--publish-shadow-repo"
      shadowCfg.repository
      "--developer-profile"
      shadowCfg.developerProfilePath
      "--developer-identity"
      shadowCfg.developerIdentity
    ]
    ++ lib.optionals (shadowCfg.tokenFile != null) [
      "--token-file"
      shadowCfg.tokenFile
    ]
    ++ lib.optional shadowCfg.shadowOnly "--shadow-only"
    ++ lib.optionals (shadowCfg.watchRef != null) [
      "--watch-ref"
      shadowCfg.watchRef
    ]
  );
in
{
  imports = lib.optional hasUpstreamWorkerDaemon inputs.kiln-fleet.nixosModules.worker-daemon;

  options.onix.kilnFleet.workerDaemon = {
    enable = lib.mkEnableOption ''
      continuous `kiln-web-service worker-daemon` (self-CI runner) on
      britton-desktop. Requires an operator-reviewed `kiln.web-worker.v2`
      profile JSON and its 64-hex BLAKE3 identity
    '';

    profilePath = lib.mkOption {
      type = lib.types.str;
      default = "${configDir}/worker-v2.json";
      description = "Absolute path to the reviewed `kiln.web-worker.v2` profile JSON.";
    };

    identity = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Expected 64-lowercase-hex BLAKE3 digest of `profilePath`.";
    };

    pollMs = lib.mkOption {
      type = lib.types.ints.positive;
      default = 2000;
      description = "Poll interval in milliseconds for active runs.";
    };

    maxJobs = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = null;
      description = "Optional maximum runs to execute before exiting cleanly.";
    };

    gracefulShutdownSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Seconds systemd waits after SIGTERM before force-stopping.";
    };

    extraReadWritePaths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        workDir
        "${ownerHome}/.cargo-target"
      ];
      description = "Writable paths required by worker-daemon job execution.";
    };

    shadowPublication = {
      enable = lib.mkEnableOption "publishing `kiln/ci-shadow` statuses once runs reach a terminal matrix";

      repository = lib.mkOption {
        type = lib.types.str;
        default = "OnixResearch/kiln";
        description = "Target `OWNER/REPO` for shadow status publication.";
      };

      developerProfilePath = lib.mkOption {
        type = lib.types.str;
        default = "${configDir}/developer.json";
        description = "Absolute path to the developer profile JSON used for matrix reads.";
      };

      developerIdentity = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "64-lowercase-hex BLAKE3 digest of `developerProfilePath`.";
      };

      tokenFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional absolute path to a GitHub/forge token file for shadow status publication.";
      };

      shadowOnly = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Observe terminal runs and publish `kiln/ci-shadow` without executing duplicate jobs (use when `kiln-web-lattice.service` executes runs).";
      };

      watchRef = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional git ref (`--watch-ref`) in the worker repository to watch for new commits and automatically trigger idempotent CI runs (requires `shadowOnly = true`).";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = lib.hasPrefix "/" cfg.profilePath;
          message = "onix.kilnFleet.workerDaemon.profilePath must be an absolute path";
        }
        {
          assertion = isLowerHex64 cfg.identity;
          message = "onix.kilnFleet.workerDaemon.identity must be a 64-character lowercase hex BLAKE3 digest";
        }
        {
          assertion = !shadowCfg.enable || isOwnerRepo shadowCfg.repository;
          message = "onix.kilnFleet.workerDaemon.shadowPublication.repository must match OWNER/REPO";
        }
        {
          assertion = !shadowCfg.enable || lib.hasPrefix "/" shadowCfg.developerProfilePath;
          message = "onix.kilnFleet.workerDaemon.shadowPublication.developerProfilePath must be an absolute path";
        }
        {
          assertion = !shadowCfg.enable || isLowerHex64 shadowCfg.developerIdentity;
          message = "onix.kilnFleet.workerDaemon.shadowPublication.developerIdentity must be a 64-character lowercase hex BLAKE3 digest";
        }
        {
          assertion =
            !shadowCfg.enable || shadowCfg.tokenFile == null || lib.hasPrefix "/" shadowCfg.tokenFile;
          message = "onix.kilnFleet.workerDaemon.shadowPublication.tokenFile must be null or an absolute path";
        }
        {
          assertion = !shadowCfg.shadowOnly || shadowCfg.enable;
          message = "onix.kilnFleet.workerDaemon.shadowPublication.shadowOnly requires shadowPublication.enable = true";
        }
        {
          assertion =
            shadowCfg.watchRef == null
            || (shadowCfg.shadowOnly && lib.hasPrefix "refs/" shadowCfg.watchRef);
          message = "onix.kilnFleet.workerDaemon.shadowPublication.watchRef requires shadowOnly = true and must start with refs/";
        }
      ];
    })

    (lib.optionalAttrs hasUpstreamWorkerDaemon (
      lib.mkIf cfg.enable {
        services.kiln.workerDaemon = {
          enable = true;
          package = kilnWebService;
          user = ownerUser;
          group = ownerGroup;
          inherit (cfg)
            profilePath
            identity
            pollMs
            maxJobs
            extraReadWritePaths
            gracefulShutdownSeconds
            shadowPublication
            ;
        };

        systemd.services.kiln-worker-daemon = {
          after = [
            "kiln-web-service.service"
            "kiln-fleet.service"
          ];
          wants = [
            "kiln-web-service.service"
            "kiln-fleet.service"
          ];
          unitConfig.ConditionPathExists = cfg.profilePath;
          environment.HOME = ownerHome;
          serviceConfig.Slice = "agents.slice";
        };
      }
    ))

    (lib.mkIf (!hasUpstreamWorkerDaemon && cfg.enable) {
      systemd.services.kiln-worker-daemon = {
        description = "Kiln Web Service continuous self-CI worker daemon";
        after = [
          "network-online.target"
          "kiln-web-service.service"
          "kiln-fleet.service"
        ];
        wants = [
          "network-online.target"
          "kiln-web-service.service"
          "kiln-fleet.service"
        ];
        wantedBy = [ "multi-user.target" ];
        restartTriggers = [ kilnWebService ];
        unitConfig = {
          ConditionPathExists = cfg.profilePath;
          StartLimitIntervalSec = 0;
        };
        path = [
          pkgs.coreutils
          pkgs.git
          pkgs.nix
        ];
        environment = {
          HOME = ownerHome;
        };
        serviceConfig = {
          Type = "simple";
          User = ownerUser;
          Group = ownerGroup;
          Slice = "agents.slice";
          WorkingDirectory = workDir;
          ExecStart = "${kilnWebService}/bin/kiln-web-service ${utils.escapeSystemdExecArgs workerArgs}";
          KillSignal = "SIGTERM";
          KillMode = "control-group";
          TimeoutStopSec = "${toString cfg.gracefulShutdownSeconds}s";
          Restart = "always";
          RestartSec = "5s";
          UMask = "0077";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectHome = false;
          ReadWritePaths = map (p: "-${p}") cfg.extraReadWritePaths;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
        };
      };
    })
  ];
}
