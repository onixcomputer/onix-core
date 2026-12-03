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
      # `deployLabel` (inventory policy, optional) names the system generation and changes no unit
      # or cohort document. Operator recovery rolls back one generation, and that generation must
      # run the same binding and cohort document. A label bump creates such a generation after a
      # workload switch (docs/molten-raft-cohort.md).
      system.nixos.tags = lib.optional (policy ? deployLabel) policy.deployLabel;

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
        # Aspen R3 paces the serve loop itself (`tickIntervalMs`, default 5 s between idle ticks)
        # and orders the unit after nix-daemon. A run interrupted by power loss or SIGKILL is
        # classified at the next start: it restarts on its own only when no control request is
        # pending, no job is open and every started adapter has an established crash class;
        # otherwise the start is denied with a receipt and recovery stays an operator step.
        uncleanRestart = "classify";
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
          # `productionAdmission` (inventory policy, optional) names the declared environment whose
          # exported policy and environment declaration are in
          # `modules/molten-cohort/production-admission/<environment>/`. A committed policy alone
          # admits, and only on the startup source binding it names. Unset keeps the bound denial
          # (docs/molten-raft-cohort.md).
          productionAdmission = lib.mkIf (policy ? productionAdmission) (
            let
              dir = ../../modules/molten-cohort/production-admission + "/${policy.productionAdmission}";
            in
            {
              environment = policy.productionAdmission;
              policyFile = dir + "/policy.preserves";
              environmentFile = dir + "/environment.json";
            }
          );
        };
      }
    ))
  ];
}
