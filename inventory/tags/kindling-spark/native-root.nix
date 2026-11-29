{
  config,
  lib,
  pkgs,
  ...
}:
let
  # The host declares its one disk UUID. Use it for both stage-1 and GRUB.
  rootDevice = config.fileSystems."/".device;
  uuid = lib.removePrefix "/dev/disk/by-uuid/" rootDevice;
  installer = pkgs.writeShellApplication {
    name = "spark-nixos-install-boot";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux
      pkgs.gnugrep
    ];
    text = builtins.replaceStrings [ "@rootUuid@" ] [ (lib.escapeShellArg uuid) ] (
      builtins.readFile ./install-grub.sh
    );
  };
in
{
  assertions = [
    {
      assertion =
        lib.hasPrefix "/dev/disk/by-uuid/" rootDevice
        &&
          builtins.match "[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}" uuid
          != null;
      message = "Native Spark GRUB requires the verified DGX filesystem UUID in fileSystems.\"/\".device.";
    }
  ];

  boot.loader.external = {
    enable = true;
    installHook = lib.getExe installer;
  };
  boot.loader.efi.canTouchEfiVariables = false;
  boot.kernelParams = [
    "panic=10"
    "boot.panic_on_fail"
  ];

  # Keep the existing 4 KiB swapfile when fleet defaults replace the hardware default.
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 16 * 1024;
    }
  ];

  # Preserve DGX OS before systemd reads the NixOS root's fstab and switches root.
  # Keep the retained host mount outside /run, which belongs to the initrd.
  boot.initrd.systemd.services.spark-nixos-root = {
    description = "Select the independent NixOS root on the DGX filesystem";
    requiredBy = [ "initrd-root-fs.target" ];
    requires = [ "sysroot.mount" ];
    after = [ "sysroot.mount" ];
    before = [
      "initrd-root-fs.target"
      "initrd-parse-etc.service"
    ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    script = ''
      targetRoot=/sysroot
      fail() {
        echo "$1" >&2
        exit 1
      }
      test -f "$targetRoot/var/lib/spark-nixos/root/.spark-nixos-root" || fail "Missing NixOS root marker"
      mkdir -p /mnt-dgx-os
      mount --make-rprivate / || fail "Cannot isolate mount propagation"
      mount --move "$targetRoot" /mnt-dgx-os || fail "Cannot preserve DGX root"
      mount --bind /mnt-dgx-os/var/lib/spark-nixos/root "$targetRoot" || fail "Cannot mount NixOS root"
      mkdir -p "$targetRoot/nix" "$targetRoot/home" "$targetRoot/mnt/dgx-os"
      mount --bind /mnt-dgx-os/nix "$targetRoot/nix" || fail "Cannot mount Nix store"
      mount --bind /mnt-dgx-os/home "$targetRoot/home" || fail "Cannot mount home"
      mount --move /mnt-dgx-os "$targetRoot/mnt/dgx-os" || fail "Cannot retain DGX mount"
    '';
  };

  # These mounts already exist from stage-1. Declare them to stage-2 systemd;
  # /nix and /home must not be mounted before the root-selection service.
  systemd.mounts = [
    {
      where = "/mnt/dgx-os";
      what = rootDevice;
      type = "ext4";
      options = "rw";
      before = [ "local-fs.target" ];
      requiredBy = [ "local-fs.target" ];
    }
    {
      where = "/nix";
      what = "/mnt/dgx-os/nix";
      type = "none";
      options = "bind";
      before = [ "local-fs.target" ];
      requiredBy = [ "local-fs.target" ];
      unitConfig.RequiresMountsFor = "/mnt/dgx-os";
    }
    {
      where = "/home";
      what = "/mnt/dgx-os/home";
      type = "none";
      options = "bind";
      before = [ "local-fs.target" ];
      requiredBy = [ "local-fs.target" ];
      unitConfig.RequiresMountsFor = "/mnt/dgx-os";
    }
  ];
  systemd.timers.nixos-trial-revert = {
    description = "Return an unconfirmed NixOS trial to DGX OS";
    wantedBy = [ "timers.target" ];
    unitConfig.ConditionKernelCommandLine = "nixos.trial";
    timerConfig = {
      OnBootSec = "10min";
      AccuracySec = "1s";
    };
  };
  systemd.services.nixos-trial-revert = {
    unitConfig = {
      ConditionKernelCommandLine = "nixos.trial";
      ConditionPathExists = "!/run/nixos-confirmed";
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.systemd}/bin/systemctl reboot";
    };
  };
}
