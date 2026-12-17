# Zero-Trust P2P Nix/Mantle Builder Pool Clan Service Module
#
# Adapts fzakaria/potluck's dynamic build-hook + builders-use-substitutes = true +
# systemd cgroup lending caps (CPUQuota / MemoryMax) with Mantle/Kiln zero-trust
# store admission (quorum / trusted-fleet / replay-verified) and fail-closed assertions.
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
            lib,
            pkgs,
            ...
          }:
          let
            ms = import ../../lib/mk-settings.nix { inherit lib; };
            cfg = extendSettings (ms.mkDefaults schema.peer);

            flag = name: value: lib.optionals (value != null) [ "--${name}=${toString value}" ];

            hookArgs =
              [
                cfg.hookBinary
                "--socket=${cfg.socketPath}"
                "hook"
                "--prefer=${cfg.prefer}"
                "--admission-mode=${cfg.admissionMode}"
                "--quorum-min-builders=${toString cfg.quorumMinBuilders}"
              ]
              ++ lib.concatMap (k: [ "--trusted-builder-key=${k}" ]) cfg.trustedBuilderKeys;

            daemonArgs =
              [
                cfg.hookBinary
                "--socket=${cfg.socketPath}"
                "daemon"
                "--group=${cfg.group}"
                "--admission-mode=${cfg.admissionMode}"
                "--quorum-min-builders=${toString cfg.quorumMinBuilders}"
              ]
              ++ flag "relay" cfg.relay
              ++ lib.concatMap (k: [ "--trusted-builder-key=${k}" ]) cfg.trustedBuilderKeys
              ++ lib.optionals cfg.lendEnable [
                "--lend"
                "--cpus=${toString cfg.lendCpus}"
                "--memory=${cfg.lendMemory}"
                "--jobs=${toString cfg.lendJobs}"
              ];
          in
          {
            assertions = [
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

            # Dynamic Nix build-hook + mandatory remote substitute fetching
            # (cuts closure upload volume from hundreds of MB to <1 MB).
            nix.settings = {
              build-hook = lib.escapeShellArgs hookArgs;
              builders-use-substitutes = lib.mkDefault true;
            };

            systemd.services."${serviceName}" = {
              description = "Zero-Trust P2P Nix/Mantle Builder Pool Daemon";
              wantedBy = [ "multi-user.target" ];
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              path = [ config.nix.package ];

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
}
