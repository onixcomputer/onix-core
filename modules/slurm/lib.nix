# Shared topology and constants for the Onix 3-node Slurm cluster
# (britton-desktop controller+worker, aspen3 worker, aspen1 worker) over Tailscale.
{ lib }:
rec {
  clusterName = "onix-fleet";
  controlMachine = "britton-desktop";
  controlAddr = nodes.${controlMachine}.nodeAddr;

  slurmctldPort = 6817;
  slurmdPort = 6818;
  slurmdbdPort = 6819;
  firewallPorts = [
    slurmctldPort
    slurmdPort
    slurmdbdPort
  ];

  mungeKeyGenerator = "slurm-munge-key";
  mungeKeyBytes = 1024;

  slurmctldTimeoutSeconds = 120;
  slurmdTimeoutSeconds = 300;
  returnToServiceMode = 2;

  defaultPartition = "batch";
  allowedPartitions = [
    "batch"
    "compute"
  ];

  # Conservative RealMemory values (~80-86% of actual MemTotal) so slurmd
  # registers cleanly in IDLE without memory-mismatch draining and leaves
  # headroom for host OS, desktop, and LLM services.
  nodes = {
    britton-desktop = {
      nodeAddr = "100.110.43.11";
      cpus = 32;
      realMemoryMb = 53248; # 52 GiB of 61912 MiB MemTotal (Ryzen 9 9950X3D)
    };
    aspen3 = {
      # Active Tailscale node is aspen3-1.bison-tailor.ts.net (100.108.13.4).
      nodeAddr = "100.108.13.4";
      cpus = 32;
      realMemoryMb = 106496; # 104 GiB of 124411 MiB MemTotal (Strix Halo 128 GiB)
    };
    aspen1 = {
      nodeAddr = "100.100.103.95";
      cpus = 32;
      realMemoryMb = 98304; # 96 GiB conservative ceiling on 128 GiB Strix Halo unified RAM
    };
  };

  nodeNames = [
    "britton-desktop"
    "aspen3"
    "aspen1"
  ];

  nodeDefinitions = map (
    name:
    let
      n = nodes.${name};
    in
    "${name} NodeAddr=${n.nodeAddr} CPUs=${toString n.cpus} RealMemory=${toString n.realMemoryMb} State=UNKNOWN"
  ) nodeNames;

  partitionDefinitions = [
    "batch Nodes=${lib.concatStringsSep "," nodeNames} Default=YES MaxTime=INFINITE State=UP"
    "compute Nodes=aspen3,aspen1 Default=NO MaxTime=INFINITE State=UP"
  ];

  # Shared account and work directory used by kiln-fleet Slurm jobs across all
  # cluster nodes (uniform UID across britton-desktop, aspen3, and aspen1).
  jobUser = "brittonr";
  workDir = "/home/${jobUser}/.local/state/kiln-fleet/slurm-work";

  # Per-job submission caps for kiln-fleet (bounded to fit worker capacity).
  fleetMaxCpus = 32;
  fleetMaxMemoryMb = 98304;
  fleetMaxGpus = 0;
  fleetMaxTimeLimitMinutes = 240;
  fleetMaxInFlight = 16;
}
