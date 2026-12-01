# 3-node Slurm cluster module (controller + worker on britton-desktop; workers
# on aspen3 and aspen1) communicating exclusively over Tailscale and
# authenticated with a Clan-shared MUNGE key.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  slurm = import ./lib.nix { inherit lib; };
  hostName = config.networking.hostName;
  isController = hostName == slurm.controlMachine;
  jobAccount = config.users.users.${slurm.jobUser};
  mungeKeyPath = config.clan.core.vars.generators.${slurm.mungeKeyGenerator}.files."munge.key".path;
in
{
  assertions = [
    {
      assertion = builtins.hasAttr hostName slurm.nodes;
      message = "modules/slurm: host '${hostName}' is not declared in modules/slurm/lib.nix";
    }
    {
      assertion = builtins.hasAttr slurm.jobUser config.users.users;
      message = "modules/slurm: jobUser '${slurm.jobUser}' is not declared in users.users";
    }
  ];

  # Shared 1024-byte MUNGE key provisioned across all cluster nodes via Clan vars.
  # Shared generators must match across every machine apart from file ownership/mode.
  clan.core.vars.generators.${slurm.mungeKeyGenerator} = {
    share = true;
    files."munge.key" = {
      secret = true;
      deploy = true;
      owner = "munge";
      group = "munge";
      mode = "0400";
      restartUnits = [
        "munged.service"
        "slurmd.service"
      ];
    };
    runtimeInputs = [ pkgs.coreutils ];
    script = ''
      head -c ${toString slurm.mungeKeyBytes} /dev/urandom > "$out/munge.key"
    '';
  };

  services.munge = {
    enable = true;
    password = mungeKeyPath;
  };

  # Note: services.slurm automatically installs wrapped Slurm CLI tools (sinfo,
  # squeue, sbatch, scancel, srun, sacct, scontrol) into environment.systemPackages
  # with SLURM_CONF pre-wired. We also publish /etc/slurm below so unwrapped
  # binaries (such as kiln-fleet calling ${pkgs.slurm}/bin/*) resolve slurm.conf
  # identically.
  services.slurm = {
    package = pkgs.slurm;
    clusterName = slurm.clusterName;
    server.enable = isController;
    client.enable = true;
    nodeName = slurm.nodeDefinitions;
    partitionName = slurm.partitionDefinitions;
    procTrackType = "proctrack/cgroup";
    extraCgroupConfig = ''
      CgroupPlugin=autodetect
      ConstrainCores=yes
      ConstrainRAMSpace=yes
    '';
    extraConfig = ''
      SlurmctldHost=${slurm.controlMachine}(${slurm.controlAddr})
      SlurmctldPort=${toString slurm.slurmctldPort}
      SlurmdPort=${toString slurm.slurmdPort}
      AuthType=auth/munge
      CryptoType=crypto/munge
      ReturnToService=${toString slurm.returnToServiceMode}
      SlurmctldTimeout=${toString slurm.slurmctldTimeoutSeconds}
      SlurmdTimeout=${toString slurm.slurmdTimeoutSeconds}
      SelectType=select/cons_tres
      SelectTypeParameters=CR_Core_Memory
      TaskPlugin=task/cgroup
      MpiDefault=none
      SlurmctldPidFile=/run/slurmctld.pid
      SlurmdPidFile=/run/slurmd.pid
      SlurmdSpoolDir=/var/spool/slurmd
    '';
  };

  environment.etc."slurm".source = config.services.slurm.etcSlurm;

  # Ensure the shared Slurm job work_dir exists with uniform ownership across
  # all cluster nodes (britton-desktop, aspen3, aspen1) so sbatch --chdir and
  # --output/--error paths resolve identically regardless of placement.
  systemd.tmpfiles.rules = [
    "d ${jobAccount.home}/.local 0755 ${slurm.jobUser} ${jobAccount.group} -"
    "d ${jobAccount.home}/.local/state 0755 ${slurm.jobUser} ${jobAccount.group} -"
    "d ${builtins.dirOf slurm.workDir} 0700 ${slurm.jobUser} ${jobAccount.group} -"
    "d ${slurm.workDir} 0750 ${slurm.jobUser} ${jobAccount.group} -"
  ];

  # Expose Slurm ports ONLY on Tailscale, never on LAN or public interfaces.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = slurm.firewallPorts;

  # Work around nixpkgs slurm.nix referencing "munge.service" instead of
  # "munged.service", ensure Tailscale is up before binding/registering, and
  # recover cleanly from transient tailnet startup races.
  systemd.services.slurmd = {
    after = [
      "munged.service"
      "tailscaled.service"
    ]
    ++ lib.optional isController "slurmctld.service";
    requires = [ "munged.service" ];
    wants = [ "tailscaled.service" ];
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  systemd.services.slurmctld = lib.mkIf isController {
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    partOf = [ "munged.service" ];
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
