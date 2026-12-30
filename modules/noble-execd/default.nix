# Zero-Trust Noble .npkg Gate-17 Execution Admission Daemon Clan Service Module
#
# Packages a hardened systemd service for:
#   - noble-execd.service (Unix-socket .npkg v3 PCC verification & content-addressed ELF cache daemon)
#   - optional zero-kernel-patch boot.binfmt.registrations.noble-npkg (NPKG\x03\x00\x00\x00 -> noble-exec)
#
# Fail-closed assertions enforce production SP 800-208 LMS root key custody by default,
# socket confinement under /run/, absolute cache/binary paths, and bounded concurrency (1..=64).
{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };

  serviceName = "noble-execd";
  serviceUser = serviceName;
  serviceGroup = serviceName;
  restartDelay = "1s";
  maxJobsCeiling = 64;
in
{
  _class = "clan.service";

  manifest = {
    name = "noble-execd";
    description = "Zero-trust Noble .npkg v3 execution admission daemon and opt-in binfmt_misc handler";
    readme = "Runs hardened noble-execd Unix-socket admission daemon with SP 800-208 LMS root key verification, fsverity/rehash cache protection, and opt-in binfmt_misc NPKG v3 execution";
    categories = [
      "Security"
      "System"
    ];
  };

  roles.peer = {
    description = "Fleet host running hardened noble-execd .npkg v3 admission daemon";
    interface = mkSettings.mkInterface schema.peer;

    perInstance =
      { extendSettings, ... }:
      {
        nixosModule =
          {
            lib,
            pkgs,
            ...
          }:
          let
            ms = import ../../lib/mk-settings.nix { inherit lib; };
            cfg = extendSettings (ms.mkDefaults schema.peer);

            execdArgs =
              [
                cfg.execdBinary
                "--socket"
                cfg.socketPath
                "--cache-dir"
                cfg.cacheDir
                "--fsverity"
                "auto"
                "--cache-verify"
                "rehash"
                "--socket-mode"
                "0600"
              ]
              ++ lib.optionals (cfg.lmsPubkeyFile != null) [
                "--pubkey-json"
                cfg.lmsPubkeyFile
              ];

            preflightScript = pkgs.writeShellApplication {
              name = "${serviceName}-preflight";
              runtimeInputs = [
                pkgs.coreutils
              ];
              text = ''
                set -euo pipefail
                install -d -m 0700 "${cfg.cacheDir}"
                ${lib.optionalString (cfg.lmsPubkeyFile != null) ''
                  test -r "${cfg.lmsPubkeyFile}"
                ''}
              '';
            };
          in
          {
            assertions = [
              {
                assertion =
                  (!cfg.requireProductionLmsKey || cfg.lmsPubkeyFile != null)
                  && (cfg.lmsPubkeyFile == null || lib.hasPrefix "/" cfg.lmsPubkeyFile);
                message = "noble-execd: requireProductionLmsKey = true requires a non-null absolute lmsPubkeyFile path (E_WITNESS_INVALID_PUBKEY_JSON)";
              }
              {
                assertion = lib.hasPrefix "/run/" cfg.socketPath;
                message = "noble-execd: socketPath must be an absolute path under /run/";
              }
              {
                assertion = lib.hasPrefix "/" cfg.cacheDir;
                message = "noble-execd: cacheDir must be an absolute path";
              }
              {
                assertion = cfg.maxConcurrentJobs >= 1 && cfg.maxConcurrentJobs <= maxJobsCeiling;
                message = "noble-execd: maxConcurrentJobs must be within 1..=${toString maxJobsCeiling}";
              }
              {
                assertion = !cfg.binfmtEnable || lib.hasPrefix "/" cfg.execBinary;
                message = "noble-execd: binfmtEnable = true requires execBinary to be an absolute path";
              }
            ];

            users.users.${serviceUser} = {
              isSystemUser = true;
              group = serviceGroup;
              home = "/var/cache/${serviceName}";
              createHome = false;
            };
            users.groups.${serviceGroup} = { };

            systemd.services.${serviceName} = {
              description = "Noble .npkg Execution Admission & Verified Cache Daemon";
              wantedBy = [ "multi-user.target" ];
              after = [ "local-fs.target" ];
              before = lib.optionals cfg.binfmtEnable [ "systemd-binfmt.service" ];
              serviceConfig = {
                Type = "simple";
                User = serviceUser;
                Group = serviceGroup;
                RuntimeDirectory = serviceName;
                RuntimeDirectoryMode = "0750";
                CacheDirectory = serviceName;
                CacheDirectoryMode = "0700";
                UMask = "0077";
                NoNewPrivileges = true;
                PrivateTmp = true;
                ProtectSystem = "strict";
                ProtectHome = true;
                ProtectKernelTunables = true;
                ProtectKernelModules = true;
                ProtectControlGroups = true;
                RestrictAddressFamilies = [ "AF_UNIX" ];
                RestrictNamespaces = true;
                LockPersonality = true;
                MemoryDenyWriteExecute = true;
                SystemCallArchitectures = "native";
                MemoryMax = cfg.memoryMax;
                CPUQuota = cfg.cpuQuota;
                TasksMax = cfg.maxConcurrentJobs * 4 + 16;
                Environment = [
                  "NOBLE_EXECD_MAX_CONCURRENT_JOBS=${toString cfg.maxConcurrentJobs}"
                ];
                ReadWritePaths = lib.unique [
                  "/run/${serviceName}"
                  (builtins.dirOf cfg.socketPath)
                  cfg.cacheDir
                ];
                ReadOnlyPaths = lib.optionals (cfg.lmsPubkeyFile != null) [
                  cfg.lmsPubkeyFile
                ];
                ExecStartPre = "${preflightScript}/bin/${serviceName}-preflight";
                ExecStart = lib.escapeShellArgs execdArgs;
                Restart = "on-failure";
                RestartSec = restartDelay;
              };
            };

            boot.binfmt.registrations = lib.mkIf cfg.binfmtEnable {
              noble-npkg = {
                recognitionType = "magic";
                offset = 0;
                magicOrExtension = ''NPKG\x03\x00\x00\x00'';
                interpreter = cfg.execBinary;
                openBinary = true;
                matchCredentials = true;
                wrapInterpreterInShell = false;
              };
            };
          };
      };
  };
}
