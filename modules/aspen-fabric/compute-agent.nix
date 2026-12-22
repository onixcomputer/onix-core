# Declarative Aspen Compute Agent NixOS module (`aspen-compute-agent.service`).
#
# Publishes host compute capacity offers on a 2-second cadence to the Aspen
# Dataspace (`onix.mesh.compute.offers.v1`) and actuates compute reservations
# (`onix.mesh.lease.v1`) inside delegated cgroup v2 subtrees with device group
# access (`video`, `render`) across all 5 fleet hosts (`britton-desktop`,
# `aspen1`, `aspen2`, `aspen3`, `britton-mac-pro`).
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
  cfg = config.services.aspen-compute-agent;
  json = pkgs.formats.json { };
  hostName = config.networking.hostName;
  hasLanInterface = builtins.hasAttr hostName fleet.lanInterfaces;
  lanInterface = fleet.lanInterfaces.${hostName} or null;
  lanAddress = fleet.lanAddresses.${hostName} or "127.0.0.1";
  irohEndpointId = fleet.irohEndpointIds.${hostName} or null;
  systemArch = pkgs.stdenv.hostPlatform.parsed.cpu.name;

  hostHardwareHints = {
    britton-desktop = {
      role = "control-plane-compute";
      memoryGiB = 60;
      capabilities = [
        "p150"
        "tt-metalium"
        "fast-build"
        "raft-voter"
        "x86_64-linux"
      ];
      accelerators = [
        {
          id = "tt-p150-0";
          kind = "tenstorrent-blackhole-p150";
          runtime = "tt-metalium";
          device = "/dev/tenstorrent/0";
          vram_gib = 32;
          unified_memory = false;
        }
        {
          id = "tt-p150-1";
          kind = "tenstorrent-blackhole-p150";
          runtime = "tt-metalium";
          device = "/dev/tenstorrent/1";
          vram_gib = 32;
          unified_memory = false;
        }
        {
          id = "amd-igpu-0";
          kind = "amd-igpu";
          runtime = "vulkan";
          device = "/dev/dri/renderD128";
          vram_gib = 2;
          unified_memory = true;
        }
      ];
    };
    aspen1 = {
      role = "rdma-inference-voter";
      memoryGiB = 128;
      capabilities = [
        "rocm"
        "vulkan"
        "gpu"
        "unified-memory"
        "thunderbolt-rdma"
        "raft-voter"
        "x86_64-linux"
      ];
      accelerators = [
        {
          id = "amd-strix-halo-0";
          kind = "amd-radeon-8060s";
          runtime = "rocm-vulkan";
          device = "/dev/dri/renderD128";
          kfd_device = "/dev/kfd";
          vram_gib = 100;
          unified_memory = true;
        }
      ];
    };
    aspen2 = {
      role = "rdma-inference-voter";
      memoryGiB = 64;
      capabilities = [
        "rocm"
        "vulkan"
        "gpu"
        "unified-memory"
        "thunderbolt-rdma"
        "raft-voter"
        "x86_64-linux"
      ];
      accelerators = [
        {
          id = "amd-strix-halo-0";
          kind = "amd-radeon-8060s";
          runtime = "rocm-vulkan";
          device = "/dev/dri/renderD128";
          kfd_device = "/dev/kfd";
          vram_gib = 48;
          unified_memory = true;
        }
      ];
    };
    aspen3 = {
      role = "workstation-burst-compute";
      memoryGiB = 128;
      capabilities = [
        "rocm"
        "vulkan"
        "cuda"
        "gpu"
        "unified-memory"
        "workstation"
        "x86_64-linux"
      ];
      accelerators = [
        {
          id = "amd-strix-halo-0";
          kind = "amd-radeon-8060s";
          runtime = "rocm-vulkan";
          device = "/dev/dri/renderD128";
          kfd_device = "/dev/kfd";
          vram_gib = 100;
          unified_memory = true;
        }
        {
          id = "nvidia-egpu-0";
          kind = "nvidia-rtx-5080-usb4-egpu";
          runtime = "cuda-vulkan";
          device = "/dev/dri/renderD129";
          vram_gib = 16;
          unified_memory = false;
          hotplug = true;
        }
      ];
    };
    britton-mac-pro = {
      role = "aarch64-mlx-inference-builder";
      memoryGiB = 192;
      capabilities = [
        "mlx"
        "vulkan"
        "vaapi"
        "gpu"
        "unified-memory"
        "aarch64-linux"
        "native-builder"
      ];
      accelerators = [
        {
          id = "apple-m2-ultra-gpu";
          kind = "apple-m2-ultra-agx";
          runtime = "mlx-vulkan-vaapi";
          device = "/dev/dri/renderD128";
          vram_gib = 144;
          unified_memory = true;
        }
      ];
    };
  };

  defaultHostHint = hostHardwareHints.${hostName} or {
    role = "generic-compute";
    memoryGiB = 8;
    capabilities = [ pkgs.stdenv.hostPlatform.system ];
    accelerators = [ ];
  };

  fleetPeers = lib.mapAttrsToList (peerHost: addr: {
    host = peerHost;
    lan_address = addr;
    iroh_port = cfg.irohPort;
    iroh_endpoint_id = fleet.irohEndpointIds.${peerHost};
    iroh_url = "iroh://${fleet.irohEndpointIds.${peerHost}}@${addr}:${toString cfg.irohPort}";
  }) (lib.filterAttrs (peerHost: _: peerHost != hostName) fleet.lanAddresses);

  computeAgentConfigFile = json.generate "aspen-compute-agent-config.json" {
    schema = "aspen.compute-agent.config.v1";
    node_id = "node:${hostName}";
    host = hostName;
    role = cfg.role;
    arch = systemArch;
    platform = pkgs.stdenv.hostPlatform.system;
    state_dir = cfg.stateDir;
    offer_path = cfg.offerPath;
    publish_interval_seconds = cfg.publishIntervalSeconds;
    cgroup_v2 = {
      delegated = true;
      slice = "aspen-compute-agent.service";
    };
    device_groups = cfg.supplementaryGroups;
    hardware = {
      memory_gib = cfg.memoryGiB;
      capabilities = cfg.capabilities;
      accelerators = cfg.accelerators;
    };
    dataspace = {
      transport = "iroh-direct-lan";
      offers_port = cfg.dataspacePort;
      lease_port = cfg.leasePort;
      listen_address = "${lanAddress}:${toString cfg.irohPort}";
      iroh_endpoint_id = irohEndpointId;
      iroh_fleet_registry = "/etc/kiln/iroh-fleet.json";
      peers = fleetPeers;
    };
  };

  acceleratorIds = map (a: a.id) cfg.accelerators;
  offerDir = builtins.dirOf cfg.offerPath;
in
{
  options.services.aspen-compute-agent = {
    enable = lib.mkEnableOption ''
      Aspen Liquid Compute offer publisher and cgroup v2 reservation actuator
      (`aspen-compute-agent.service`)
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.molten.packages.${pkgs.stdenv.hostPlatform.system}.molten-startup-source-binding;
      defaultText = lib.literalExpression "inputs.molten.packages.\${pkgs.stdenv.hostPlatform.system}.molten-startup-source-binding";
      description = ''
        Package providing `bin/aspen-compute-agent` (or the pinned Molten
        distribution during staged rollout). `ConditionFileIsExecutable` guards
        activation cleanly until the standalone binary is installed.
      '';
    };

    binaryName = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "aspen-compute-agent";
      description = "Executable basename inside `package/bin/` invoked by `aspen-compute-agent.service`.";
    };

    user = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "aspen-compute-agent";
      description = "Dedicated system user running `aspen-compute-agent.service`.";
    };

    group = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "aspen-compute-agent";
      description = "Primary group owning `aspen-compute-agent` state.";
    };

    supplementaryGroups = lib.mkOption {
      type = lib.types.listOf lib.types.nonEmptyStr;
      default = [
        "video"
        "render"
      ];
      description = "Supplementary device access groups granted to `aspen-compute-agent.service` for GPU/accelerator discovery and reservation.";
    };

    stateDir = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "/var/lib/aspen-compute-agent";
      description = "Durable local state directory for compute offer leases and reservation receipts.";
    };

    offerPath = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "/run/molten/compute-offer.v1.json";
      description = "Runtime JSON path where live host compute offers are published for Kiln metrics ingestion (`KILN_COMPUTE_OFFER_PATH`).";
    };

    publishIntervalSeconds = lib.mkOption {
      type = lib.types.ints.between 1 60;
      default = 2;
      description = "Compute capacity offer publish cadence in seconds (default 2s).";
    };

    irohPort = lib.mkOption {
      type = lib.types.port;
      default = 9432;
      description = "Direct RFC1918 LAN UDP port for Aspen Compute Agent Iroh QUIC dataspace traffic.";
    };

    dataspacePort = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "onix.mesh.compute.offers.v1";
      description = "Aspen Dataspace protocol port ID used to publish host compute offers.";
    };

    leasePort = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "onix.mesh.lease.v1";
      description = "Aspen Dataspace protocol port ID used to actuate compute reservations.";
    };

    role = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = defaultHostHint.role;
      description = "Logical compute role published in `/etc/aspen-fabric/compute-agent.json`.";
    };

    memoryGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = defaultHostHint.memoryGiB;
      description = "Host RAM hint in GiB advertised in `/etc/aspen-fabric/compute-agent.json`.";
    };

    capabilities = lib.mkOption {
      type = lib.types.listOf lib.types.nonEmptyStr;
      default = defaultHostHint.capabilities;
      description = "Declarative host compute capability tags advertised to Liquid Compute schedulers.";
    };

    accelerators = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      default = defaultHostHint.accelerators;
      description = "Declarative per-host accelerator hardware hints (GPU, NPU/Tenstorrent, Apple Silicon AGX).";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open `irohPort` UDP strictly on the host's direct LAN interface when present in the fleet inventory.";
    };

    memoryMax = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "512M";
      description = "Bounded systemd cgroup MemoryMax for the compute-agent supervisor process.";
    };

    tasksMax = lib.mkOption {
      type = lib.types.ints.positive;
      default = 256;
      description = "Bounded systemd cgroup TasksMax for the compute-agent supervisor.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          lib.hasPrefix "/" cfg.stateDir
          && !(lib.hasInfix ".." cfg.stateDir)
          && !(lib.hasPrefix "/nix/store" cfg.stateDir)
          && !(lib.hasPrefix "/run/secrets" cfg.stateDir);
        message = "services.aspen-compute-agent.stateDir must be a durable local absolute path outside /nix/store and /run/secrets (got ${cfg.stateDir})";
      }
      {
        assertion =
          lib.hasPrefix "/" cfg.offerPath
          && !(lib.hasSuffix "/" cfg.offerPath)
          && !(lib.hasInfix "//" cfg.offerPath)
          && !(lib.hasInfix ".." cfg.offerPath)
          && !(lib.hasPrefix "/nix/store" cfg.offerPath)
          && !(lib.hasPrefix "/run/secrets" cfg.offerPath)
          && offerDir != "/";
        message = "services.aspen-compute-agent.offerPath must be a normalized, traversal-free absolute file path under a non-root directory outside /nix/store and /run/secrets (got ${cfg.offerPath})";
      }
      {
        assertion = builtins.elem "video" cfg.supplementaryGroups && builtins.elem "render" cfg.supplementaryGroups;
        message = "services.aspen-compute-agent.supplementaryGroups must include both 'video' and 'render' for accelerator discovery";
      }
      {
        assertion = builtins.length (lib.unique acceleratorIds) == builtins.length acceleratorIds;
        message = "services.aspen-compute-agent.accelerators: accelerator id values must be unique";
      }
    ];

    users.groups = lib.genAttrs (lib.unique ([ cfg.group ] ++ cfg.supplementaryGroups)) (_: { });
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      extraGroups = cfg.supplementaryGroups;
      home = cfg.stateDir;
      description = "Aspen Liquid Compute offer publisher and reservation actuator";
    };

    environment.etc."aspen-fabric/compute-agent.json".source = computeAgentConfigFile;

    networking.firewall.interfaces = lib.mkIf (cfg.openFirewall && hasLanInterface) {
      ${lanInterface}.allowedUDPPorts = [ cfg.irohPort ];
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0750 ${cfg.user} ${cfg.group} -"
      "d /run/molten 0755 ${cfg.user} ${cfg.group} -"
    ];

    systemd.services.aspen-compute-agent = {
      description = "Aspen Liquid Compute offer publisher and cgroup v2 reservation actuator";
      wantedBy = [ "multi-user.target" ];
      after = [
        "local-fs.target"
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      restartTriggers = [ computeAgentConfigFile ];
      environment = {
        KILN_COMPUTE_OFFER_PATH = cfg.offerPath;
        ASPEN_COMPUTE_OFFER_PATH = cfg.offerPath;
      };
      unitConfig = {
        ConditionFileIsExecutable = "${cfg.package}/bin/${cfg.binaryName}";
      };
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        SupplementaryGroups = cfg.supplementaryGroups;
        Delegate = true;
        StateDirectory = "aspen-compute-agent";
        StateDirectoryMode = "0750";
        RuntimeDirectory = "molten";
        RuntimeDirectoryMode = "0755";
        WorkingDirectory = cfg.stateDir;
        ExecStart = lib.concatStringsSep " " [
          "${cfg.package}/bin/${cfg.binaryName}"
          "serve"
          "--config /etc/aspen-fabric/compute-agent.json"
          "--state-dir ${lib.escapeShellArg cfg.stateDir}"
          "--offer-path ${lib.escapeShellArg cfg.offerPath}"
          "--interval-secs ${toString cfg.publishIntervalSeconds}"
        ];
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 30;
        KillSignal = "SIGTERM";
        UMask = "0022";
        MemoryMax = cfg.memoryMax;
        TasksMax = cfg.tasksMax;
        # Hardening profile preserving cgroup v2 Delegate=true and GPU/accelerator device nodes.
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = false;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = false;
        InaccessiblePaths = [ "/run/secrets" ];
        ReadWritePaths = lib.unique (
          [
            cfg.stateDir
            "/run/molten"
          ]
          ++ lib.optional (offerDir != "/") offerDir
        );
        RestrictSUIDSGID = true;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];
        SystemCallArchitectures = "native";
      };
    };
  };
}
