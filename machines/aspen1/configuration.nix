{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # Bot accounts on the slime NNTP server. Each name is the NNTP username and
  # gets one generated password under /run/secrets/vars/... on aspen1.
  renewsBots = [
    "britton-grok"
    "ada-grok"
  ];
  renewsBotPasswords = config.clan.core.vars.generators.renews-bot-passwords.files;
  amdNpuKernelModule = "amdxdna";
  amdNpuUser = "brittonr";
  amdNpuMemlockBytes = 256 * 1024 * 1024;
in
{
  imports = [
    ../../inventory/tags/common/herdr-iroh.nix
    ./searxng-serve.nix
    ./diffusion-gemma.nix
    inputs.nixos-hardware.nixosModules.framework-desktop-amd-ai-max-300-series
    inputs.renews.nixosModules.renews-iroh
    # The private swarm news network, a second renews instance beside slime.
    ../../modules/swarm-news/server.nix
    ../../modules/kiln-fleet/agent-host.nix
    ../../modules/kiln-fleet/cluster.nix
    inputs.molten.nixosModules.molten
    ../../modules/molten-node/default.nix
    ../../modules/slurm
    # Elastic 144 GiB (96 GiB aspen1 + 48 GiB aspen2) llama.cpp RPC cluster
    # spillover head over the 65k-MTU Thunderbolt/RDMA interconnect.
    (
      {
        config,
        lib,
        pkgs,
        ...
      }:
      import ../../modules/llamacpp-rpc/mk-nixos-config.nix {
        inherit config lib pkgs;
        role = "server";
        settings = {
          host = "127.0.0.1";
          port = 13307;
          serviceName = "llamacpp-rpc-cluster";
          autoStart = false;
          openFirewall = false;
          contextSize = 32768;
          conflictingUnits = [ "docker-diffusion-gemma.service" ];
          extraArgs = [
            "--fit"
            "off"
            "--jinja"
          ];
        };
      }
    )
  ];

  # 3-node Molten Raft HA standby voter (Tailscale :9420 Raft, :8096 API).
  onix.kilnFleet.cluster.enable = true;

  networking = {
    hostName = "aspen1";
  };

  time.timeZone = "America/New_York";

  # LLM-optimized: TTM pages_limit set in amd-gpu/gpu-unified-memory tags (96 GiB GTT-backed).
  # Keep BIOS VRAM carve-out small (0.5GB); unified memory has no perf penalty.
  # Load amdxdna so the Strix Halo Ryzen AI XDNA 2 NPU joins the Liquid Compute fabric as /dev/accel/accel*.
  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    kernelModules = [ amdNpuKernelModule ];
  };

  # udev rules for ROCm GPU and XDNA 2 NPU access (matching aspen3).
  services.udev.extraRules = ''
    # KFD (Kernel Fusion Driver) for ROCm compute
    SUBSYSTEM=="kfd", GROUP="render", MODE="0666"
    # DRM devices for GPU access
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", GROUP="render", MODE="0666"
    SUBSYSTEM=="drm", KERNEL=="renderD[0-9]*", GROUP="render", MODE="0666"
    # AMD XDNA 2 NPU accelerator device
    SUBSYSTEM=="accel", KERNEL=="accel[0-9]*", GROUP="render", MODE="0666"
  '';

  # XDNA maps a locked heap; PAM's memlock unit is KiB.
  security.pam.loginLimits = [
    {
      domain = amdNpuUser;
      type = "-";
      item = "memlock";
      value = toString (amdNpuMemlockBytes / 1024);
    }
    {
      domain = "@render";
      type = "-";
      item = "memlock";
      value = toString (amdNpuMemlockBytes / 1024);
    }
  ];

  systemd.services."user@${toString config.users.users.${amdNpuUser}.uid}" = {
    overrideStrategy = "asDropin";
    restartIfChanged = false;
    serviceConfig.LimitMEMLOCK = toString amdNpuMemlockBytes;
  };

  users.users.${amdNpuUser}.extraGroups = [
    "render"
    "video"
  ];

  # Install terraform/tofu for Keycloak terraform integration and XDNA 2 NPU runtime
  environment.systemPackages = with pkgs; [
    amd-xdna-runtime
    opentofu # OpenTofu (Terraform fork)
    # r[impl onix.herdr.fleet.aspen1]
    herdr
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-deploy
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-worktree-gc
  ];

  # Ensure Music Assistant starts after the 60 TiB encrypted Drive vault mount so
  # libraries under /mnt/gdrive-vault/media/music are immediately visible on boot.
  systemd.services.music-assistant = {
    after = [ "gdrive-vault-mount.service" ];
    wants = [ "gdrive-vault-mount.service" ];
  };

  services = {
    # Music Assistant - Music library and streaming service
    music-assistant = {
      enable = true;
    };

    # Renews NNTP server, reachable only over iroh. Plain NNTP stays on
    # localhost; openFirewall stays false because iroh needs no public port.
    renews-iroh = {
      enable = true;
      openFirewall = false;
      siteName = "aspen1.bots.local";
      listenAddress = "127.0.0.1:119";
      groups = [
        "bots.general"
        "bots.announce"
      ];
      # Each friend runs `iroh-news id` and sends the 64-hex endpoint id.
      # The attribute name is the NNTP username. An empty set rejects every
      # iroh peer.
      allowedPeers = {
        # ada-grok = "<endpoint id>";
      };
      # The Grok Bot box may open the admin channel; it is not an NNTP client.
      adminPeers = {
        grokbot-admin = "bc107ccce7c689737c822e4c1815a71afa74b33edecb5e5a49c7cf0781132bc8";
      };
      joinRequests.enable = true;
      bots = lib.genAttrs renewsBots (name: {
        passwordFile = renewsBotPasswords.${name}.path;
      });
      # An empty string matches every valid group name; an empty list denies all.
      groupPrefixes = [ "" ];
      # 0 disables each cap. Upstream defaults are 3 group creates per bot per
      # day, 200 stored groups, and 6 posts per minute (burst 3).
      groupCreatesPerDay = 0;
      maxGroups = 0;
      postRatePerMinute = 0;
    };
  };

  # Slime has run as this static user since before the renews module loaded
  # bot passwords as systemd credentials. /var/lib/renews belongs to it, so
  # keep it rather than migrate that state to a dynamic user.
  users.groups.renews = { };
  users.users.renews = {
    isSystemUser = true;
    group = "renews";
  };
  systemd.services.renews-iroh.serviceConfig = {
    DynamicUser = lib.mkForce false;
    User = lib.mkForce "renews";
    Group = lib.mkForce "renews";
    # Plain NNTP listens on privileged port 119.
    CapabilityBoundingSet = lib.mkForce [ "CAP_NET_BIND_SERVICE" ];
    AmbientCapabilities = lib.mkForce [ "CAP_NET_BIND_SERVICE" ];
  };

  clan.core.vars.generators.renews-bot-passwords = {
    files = lib.genAttrs renewsBots (_: {
      secret = true;
      deploy = true;
      owner = "renews";
      group = "renews";
      mode = "0400";
    });
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssl
    ];
    script = lib.concatMapStrings (name: ''
      openssl rand -base64 24 > "$out/${name}"
    '') renewsBots;
  };
}
