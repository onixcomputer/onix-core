{
  inputs,
  pkgs,
  ...
}:
{
  imports = [
    ../../inventory/tags/common/herdr-iroh.nix
    ../../modules/kiln-fleet/agent-host.nix
    ../../modules/kiln-fleet/cluster.nix
    inputs.molten.nixosModules.molten
    ../../modules/molten-node/default.nix
    inputs.nixos-hardware.nixosModules.framework-desktop-amd-ai-max-300-series
  ];

  # 3-node Molten Raft HA standby voter #3 (direct LAN :9420 Raft, :9421 Iroh
  # RPC, loopback :8096 API to avoid music-assistant:8095). Replaces portable
  # laptop aspen3 so Raft quorum lives strictly on always-on hosts.
  onix.kilnFleet.cluster.enable = true;

  networking = {
    hostName = "aspen2";
  };

  time.timeZone = "America/New_York";

  # LLM-optimized: TTM pages_limit set in amd-gpu tag (100GB GTT-backed).
  # Keep BIOS VRAM carve-out small (0.5GB); unified memory has no perf penalty.
  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
  };

  # udev rules for GPU access - required for vLLM service
  services.udev.extraRules = ''
    # KFD (Kernel Fusion Driver) for ROCm compute
    SUBSYSTEM=="kfd", GROUP="render", MODE="0666"
    # DRM devices for GPU access
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", GROUP="render", MODE="0666"
    SUBSYSTEM=="drm", KERNEL=="renderD[0-9]*", GROUP="render", MODE="0666"
  '';

  # Install terraform/tofu for Keycloak terraform integration
  environment.systemPackages = with pkgs; [
    opentofu # OpenTofu (Terraform fork)
    # r[impl onix.herdr.fleet.aspen2]
    herdr
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-deploy
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-worktree-gc
  ];

  services = {
    # Music Assistant - Music library and streaming service
    music-assistant = {
      enable = true;
    };
  };
}
