{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # Keep the package source that produced the running signed cohort and Docker.
  # The root flake's newer nixpkgs still supplies the rest of the host system.
  cohortPkgs = import inputs.spark-nixos.inputs.nixpkgs {
    system = pkgs.stdenv.hostPlatform.system;
    config.allowUnfree = true;
  };
  stack = import ./kindling-spark/canonical-stack.nix {
    pkgs = cohortPkgs;
    inherit (cohortPkgs) lib;
  };
in
{
  imports = [
    inputs.spark-nixos.nixosModules.default
    ./kindling-spark/native-root.nix
  ];
  # Keep the validated memory policy. These hosts do not need desktop fonts.
  disabledModules = [
    ./common/berkeley-mono-font.nix
    ./common/zswap.nix
  ];
  # The GB10 hardware module already declares its consoles and baud rate.
  srvos.boot.consoles = [ ];

  nixpkgs.hostPlatform = "aarch64-linux";
  system.stateVersion = "26.05";
  # This is an existing installation, not a newly generated Clan state version.
  clan.core.settings.state-version.enable = lib.mkForce false;
  clan.core.deployment.requireExplicitUpdate = true;

  hardware.dgx-spark = {
    enable = true;
    use64kKernel = false;
    cppcAutonomousMode = false;
    gpuClockCap = 2200;
  };
  # NVIDIA is already part of the Canonical-signed kernel cohort.
  boot.kernelPackages = lib.mkForce stack.kernelPackages;
  boot.extraModulePackages = lib.mkForce [ ];
  hardware.nvidia.package = lib.mkForce stack.driver;
  services.fwupd.enable = lib.mkForce false;
  # A unit refresh must not release the live GPU ceiling through ExecStop.
  systemd.services.gpu-clock-cap = {
    reloadIfChanged = true;
    serviceConfig.ExecReload = "${config.hardware.nvidia.package.bin}/bin/nvidia-smi --lock-gpu-clocks=0,${toString config.hardware.dgx-spark.gpuClockCap}";
  };
  # Driver changes need a deliberate reboot, not a persistence-daemon restart.
  systemd.services.nvidia-persistenced.restartIfChanged = false;
  # Docker requires this unit. Stopping it also stops live model containers.
  systemd.services.nvidia-container-toolkit-cdi-generator.restartIfChanged = false;

  services.kindling = {
    enable = true;
    openFirewall = true;
    console.enable = true;
  };

  networking = {
    useNetworkd = lib.mkForce true;
    networkmanager.enable = lib.mkForce false;
    # Retain the working iptables/Docker policy during the ownership cutover.
    nftables.enable = lib.mkForce false;
    useDHCP = false;
    nameservers = [ "192.168.1.1" ];
    firewall = {
      trustedInterfaces = [
        "enp1s0f0np0"
        "enP2p1s0f1np1"
      ];
      allowedTCPPorts = [ 8888 ];
    };
  };
  services.resolved.enable = true;
  systemd.services.systemd-networkd.stopIfChanged = false;
  systemd.services.systemd-networkd.restartIfChanged = false;

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = lib.mkForce "no";
    };
  };
  # Shared user defaults must not renumber the existing DGX disk's owner or
  # grant additional keys. Preserve the identity from the verified host config.
  users.mutableUsers = lib.mkForce false;
  users.groups.brittonr.gid = lib.mkForce 1000;
  users.users.brittonr = {
    isNormalUser = true;
    uid = lib.mkForce 1000;
    group = "brittonr";
    shell = lib.mkForce pkgs.bashInteractive;
    extraGroups = lib.mkForce [
      "wheel"
      "docker"
    ];
    createHome = false;
    openssh.authorizedKeys.keys = lib.mkForce [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework"
    ];
  };
  users.users.root.openssh.authorizedKeys.keys = lib.mkForce [ ];
  security.sudo.wheelNeedsPassword = false;

  virtualisation.docker = {
    enable = true;
    package = cohortPkgs.docker;
  };
  hardware.nvidia-container-toolkit.enable = true;
  # A source cutover must not tear down the live TP3 containers. Docker bundles
  # its containerd, and both keep the validated package until explicitly moved.
  systemd.services.docker = {
    restartIfChanged = false;
    stopIfChanged = false;
  };

  # Keep Docker metadata in the independent NixOS root. Only the verified model
  # cache directories are shared with DGX OS.
  systemd.mounts =
    map
      (path: {
        where = path;
        what = "/mnt/dgx-os${path}";
        type = "none";
        options = "bind";
        before = [ "local-fs.target" ];
        requiredBy = [ "local-fs.target" ];
        unitConfig.RequiresMountsFor = "/mnt/dgx-os";
      })
      [
        "/var/tmp/models"
        "/var/tmp/dsv41-vllm-cache"
        "/var/tmp/dsv41-flashinfer"
        "/var/tmp/dsv41-triton"
      ];

  services.tailscale.enable = true;
  nix.settings = {
    max-jobs = 2;
    cores = 4;
    trusted-users = lib.mkForce [
      "root"
      "brittonr"
    ];
    experimental-features = lib.mkForce [
      "nix-command"
      "flakes"
      "auto-allocate-uids"
    ];
  };
  nix.package = lib.mkForce cohortPkgs.nixVersions.nix_2_35;
  environment.systemPackages = with pkgs; [
    curl
    jq
    pciutils
    usbutils
    rdma-core
    iproute2
    ethtool
    python3
  ];
}
