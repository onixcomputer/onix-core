# A guest VM of Aspen's live Raft cohort (docs/molten-raft-cohort.md). Each
# guest is a Cloud Hypervisor VM (cloud-hypervisor-guest tag) on one of the
# molten-raft-cohort-host machines, on that host's routed VM subnet.
#
# The policy (guests, cohorts, ports, workload, NTP servers) is
# inventory/tags/molten-raft-cohort.json. This tag
#   - gives the guest its disk layout, root SSH and NTP by address;
#   - declares its node keys and the shared operator key as clan vars
#     (modules/molten-cohort/guest-generators.nix);
#   - runs the Molten node daemon from the pinned Aspen binding once the
#     source-signer public key is committed;
#   - runs Aspen's coordination service when the guest is in `activeCohort`,
#     the pinned Aspen exports `nixosModules.molten-coordination`, and every
#     public key the cohort needs is committed;
#   - admits the cohort ports from the cohort VM subnets, and the public
#     endpoint from the controller host.
# Until a prerequisite exists the corresponding services stay off: nothing
# runs on partial key material or an unsigned trust selection.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cohort = import ../../modules/molten-cohort/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  inherit (cohort) policy;

  hostname = config.networking.hostName;
  guest = policy.guests.${hostname} or null;
  isActive = lib.elem hostname cohort.activeMembers;
  system = pkgs.stdenv.hostPlatform.system;
  generators = config.clan.core.vars.generators;

  binding = inputs.molten.packages.${system}.molten-startup-source-binding;
  hasCoordination = inputs.molten.nixosModules ? molten-coordination;

  sourceTrust = import ../../modules/molten-cohort/source-trust.nix {
    inherit pkgs lib binding;
    # The verifier Aspen's own source-trust signing uses (its nixpkgs' nix).
    verifier = inputs.molten.inputs.nixpkgs.legacyPackages.${system}.nix;
    publicKey = cohort.sourceSignerPublicKey;
  };
  cohortFile = import ../../modules/molten-cohort/cohort.nix {
    inherit
      pkgs
      lib
      cohort
      binding
      ;
    checker = inputs.molten-checker.packages.${system}.semantic-history-contract;
    nickel = inputs.molten.inputs.nickel-cli.packages.${system}.default;
    moltenSource = inputs.molten;
  };
  publicKeysFile = pkgs.writeText "molten-cohort-keys.json" (
    builtins.toJSON cohort.publicKeysManifest
  );

  nodeReady = guest != null && cohort.sourceSignerPublicKey != null;
  cohortReady = nodeReady && isActive && hasCoordination && cohort.missingPublicEntries == [ ];
  pending =
    lib.optional (cohort.sourceSignerPublicKey == null) cohort.sourceSignerPublicKeyFile
    ++ cohort.missingPublicEntries
    ++ lib.optional (!hasCoordination) "inputs.molten.nixosModules.molten-coordination (repin molten)";

  subnets = "{ ${lib.concatStringsSep ", " cohort.vmSubnets} }";
  inherit (policy) ports;

  # Aspen's bounded loop (nix/modules/molten.nix) reruns `node serve` back to
  # back with no wait: about 1,400 ticks a second, each writing a heartbeat
  # receipt, measured at 19-34 MB/s of disk writes per guest on 2026-11-30.
  # The cohort reads none of those heartbeats (coordination readiness reads
  # the node's startup and health receipts and its lock), so the deployment
  # paces the loop: Aspen's serve command, stop file and trap, with an
  # interruptible pause between bounded runs. This is a deployment deviation
  # from Aspen's reviewed loop, and the cohort evidence states it.
  nodeLoop = {
    maxTicks = 60;
    pauseSeconds = 60;
  };
  moltenCfg = config.services.molten;
  nodeEvidence = "${moltenCfg.stateDir}/evidence";
  pacedNodeLoop = pkgs.writeShellScript "molten-paced-loop" ''
    set -euo pipefail
    rm -f ${lib.escapeShellArg "${moltenCfg.stateDir}/stop"}
    trap 'touch ${lib.escapeShellArg "${moltenCfg.stateDir}/stop"}; exit 0' TERM INT
    while [ ! -e ${lib.escapeShellArg "${moltenCfg.stateDir}/stop"} ]; do
      ${lib.escapeShellArg "${moltenCfg.package}"}/bin/molten node serve \
        --state-root ${lib.escapeShellArg moltenCfg.stateDir} \
        --max-ticks ${toString moltenCfg.maxTicks} \
        --max-requests-per-tick ${toString moltenCfg.maxRequestsPerTick} \
        --receipt-out ${lib.escapeShellArg "${nodeEvidence}/service.preserves"}
      sleep ${toString nodeLoop.pauseSeconds} &
      wait $! || true
    done
  '';
in
{
  imports = [
    inputs.molten.nixosModules.molten
    (import ../../modules/molten-cohort/guest-generators.nix cohort)
    ../../modules/molten-cohort/guest-disk.nix
  ]
  ++ lib.optional hasCoordination inputs.molten.nixosModules.molten-coordination;

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = guest != null;
          message = ''
            The molten-raft-cohort tag is for cohort guests only; ${hostname} is not in
            inventory/tags/molten-raft-cohort.json `guests`.
          '';
        }
      ];
      warnings = lib.optional (isActive && !cohortReady) ''
        molten-raft-cohort: the coordination service on ${hostname} stays off until these exist:
        ${lib.concatStringsSep ", " pending}.
      '';
    }

    (lib.mkIf (guest != null) {
      # Root SSH for clan deploys and the campaign controller; the hosts'
      # forward filter admits it only from the controller host.
      services.openssh = {
        enable = true;
        settings = {
          PermitRootLogin = "prohibit-password";
          PasswordAuthentication = false;
        };
      };

      # Guests have NTP egress but no DNS, so name the servers by address.
      networking.timeServers = lib.mkForce policy.ntpServers;
      services.timesyncd.enable = true;

      # zram swap — no physical swap partition in a lightweight VM.
      zramSwap.enable = true;

      networking.firewall.extraInputRules = ''
        ip saddr ${subnets} udp dport { ${toString ports.peer}, ${toString ports.client} } counter accept comment "molten raft cohort: member peer and client UDP"
        ip saddr { ${lib.concatStringsSep ", " cohort.vmSubnets}, ${cohort.controllerAddress} } tcp dport ${toString ports.public} counter accept comment "molten raft cohort: public endpoint"
      '';
    })

    (lib.mkIf nodeReady {
      services.molten = {
        enable = true;
        package = binding;
        nodeId = cohort.nodeIdOf hostname;
        sourceTrustFile = "${sourceTrust}";
        inherit (nodeLoop) maxTicks;
      };
      systemd.services.molten = {
        # Stop before nix-daemon at shutdown: each serve run's source verifier
        # runs `nix store verify` through the daemon. On 2026-11-30 a guest's
        # loop failed when the daemon stopped first, no shutdown receipt was
        # written, and the next boot's `node run` refused to start.
        after = [
          "nix-daemon.service"
          "nix-daemon.socket"
        ];
        serviceConfig.ExecStart = lib.mkForce pacedNodeLoop;
      };
    })

    # Only defined when the pinned Aspen declares the options.
    (lib.optionalAttrs hasCoordination (
      lib.mkIf cohortReady {
        services.molten-coordination = {
          enable = true;
          member = hostname;
          inherit cohortFile publicKeysFile;
          operatorKeyFile = generators.${cohort.operatorGenerator}.files."operator.key".path;
          probeKeyFile = generators.${cohort.nodeGenerator}.files."probe.key".path;
          transportKeyFile = generators.${cohort.nodeGenerator}.files."transport.key".path;
          inherit (policy) renewOnCalendar;
        };
      }
    ))
  ];
}
