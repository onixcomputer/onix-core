{
  config,
  inputs,
  lib,
  pkgs,
  utils,
  ...
}:
let
  zfsHostId = "81f6943b";
  niriPackage = inputs.niri.packages.${pkgs.stdenv.hostPlatform.system}.niri;
  amdNpuKernelModule = "amdxdna";
  amdNpuUser = "brittonr";
  amdNpuMemlockBytes = 256 * 1024 * 1024;
  irCameraDevice = "/dev/v4l/by-path/pci-0000:c4:00.4-usb-0:1:1.2-video-index0";
  touchScreenI2cDevice = "i2c-ELAN9008:00";
  hardwareAccessMode = "0666";
  renderGroup = "render";
  c0sdGroup = "c0sd";
  sdhciPciDriverPath = "/sys/bus/pci/drivers/sdhci-pci";
  sdhciDriverControlMode = "0660";
  mpvVolumeMaxPercent = 120;
  usb4PciePrefetchWindow = "1G";
  bluetoothAudioCodecs = [
    "ldac"
    "lc3"
    "aac"
    "sbc_xq"
    "sbc"
  ];
  bluetoothAudioRoles = [
    "a2dp_sink"
    "a2dp_source"
    "bap_sink"
    "bap_source"
    "hsp_hs"
    "hsp_ag"
    "hfp_hf"
    "hfp_ag"
  ];
  ldacQualityMode = "hq";
  touchpadTapToClick = false;
  usb4PciRescanDelaySeconds = 2;
  pciRescanPath = "/sys/bus/pci/rescan";
  leviathanBuilderHost = "leviathan.cymric-daggertooth.ts.net";
  leviathanBuilderHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMeSXZNbJuMapeK3JL7B/NfIo1ER8omtbPqTGMK1KNIj";
  leviathanBuilderMaxJobs = 16;
  leviathanBuilderSpeedFactor = 20;
  leviathanBuilderSshKey = config.clan.core.vars.generators.nix-builder-ssh.files."id_ed25519".path;
  # r[impl onix.radicle_replica.desktop_isolation]
  radicleDesktopUserName = "brittonr";
  radicleDesktopUserUid = config.users.users.${radicleDesktopUserName}.uid;
  radicleDesktopUserSliceName = "user-${toString radicleDesktopUserUid}";
  radicleManagedNodePort = config.services.radicle.node.listenPort;
  radicleManagedNodeBindRule = "tcp:${toString radicleManagedNodePort}";
  radicleDesktopHome = "/home/${radicleDesktopUserName}/.radicle";
  radicleDesktopSocket = "${radicleDesktopHome}/node/control.sock";
  radicleDesktopNodeListenAddress = "127.0.0.1:0";
  radicleDesktopPackage = import ../../modules/radicle-desktop/package.nix { inherit pkgs lib; } {
    desktopHome = radicleDesktopHome;
    desktopSocket = radicleDesktopSocket;
    nodeListenAddress = radicleDesktopNodeListenAddress;
  };
  # Serve the ptyZZZ web terminal on the tailscale address only — the page is
  # a full interactive shell, so it must not touch the LAN interface.
  ptyzzzListenAddress = "100.108.13.4";
  ptyzzzPackage = pkgs.ptyzzz;
  # r[impl onix.aspen3.herdr_app.install]
  # r[impl onix.aspen3.herdr_app.source]
  # Herdr's desktop app (herdr-app) and the herdr-core it drives come from the
  # pinned llm-agents package set. It is a separate Herdr generation from the
  # wrapped `herdr` terminal multiplexer above, so it keeps its own
  # ~/.config/herdr-app state and does not load the fleet plugin registry.
  herdrAppPackage = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-app;
  # Native Linux Rune client for the personal Rex server (systemd user service `rex`).
  rexRunePackage = inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.rex-rune;
  # serve.nu + vendored fonts from the pinned ptyZZZ source; HERE-relative
  # paths resolve inside this store path. The line-height patch fixes the
  # demo's row geometry: the CSS used an 18px (1.2857em) line-height while
  # rows, cursor placement, and the resize fit all assume 1.2em, so the grid
  # drifted visually once scrollback grew past a screenful.
  ptyzzzServeEnv =
    pkgs.runCommand "ptyzzz-serve"
      {
        src = pkgs.ptyzzz.src;
        nativeBuildInputs = [ pkgs.gnused ];
      }
      ''
        mkdir -p $out/share/ptyzzz
        sed 's|font:14px/18px|font:14px/1.2|' $src/serve.nu > $out/share/ptyzzz/serve.nu
        chmod +x $out/share/ptyzzz/serve.nu
        cp -r $src/static $out/share/ptyzzz/static
      '';
in
{
  imports = [
    ../../inventory/tags/common/herdr-iroh.nix
    ../../modules/kiln-fleet/agent-host.nix
    # Voter #3 retired from portable laptop aspen3 to always-on aspen2 so
    # unplugging aspen3 never threatens 3-node Kiln/Molten Raft quorum.
    # aspen3 stays an enrolled non-voting learner/agent host + native Molten node.
    inputs.molten.nixosModules.molten
    ../../modules/molten-node/default.nix
    # aspen3 stays a Slurm compute node: modules/slurm/lib.nix lists it in
    # the cluster's node set and `compute` partition, so dropping the worker
    # here would leave the controller with a permanently DOWN node.
    ../../modules/slurm
    ./disko.nix
    ./optional-usb-nvme.nix
    ./power-profile.nix
    ./storage.nix
    ./tablet-mode.nix
    ../../modules/pi-branchfs/nixos.nix
    ../../modules/meshtop
    inputs.earwig.nixosModules.default
    # GZ302EAC is Strix Halo; do not inherit GV302X sleep/PCIe quirks.
    inputs.nixos-hardware.nixosModules.common-cpu-amd-pstate
    inputs.nixos-hardware.nixosModules.common-gpu-amd
    inputs.nixos-hardware.nixosModules.common-pc-laptop
    inputs.nixos-hardware.nixosModules.common-pc-ssd
  ];

  networking = {
    hostName = "aspen3";
    hostId = zfsHostId;

    # Retain the existing MediaTek roaming policy without unrelated model quirks.
    wireless.iwd.settings =
      lib.mkIf (config.networking.wireless.iwd.enable && config.networking.wireless.scanOnLowSignal)
        {
          General = {
            RoamThreshold = -75;
            RoamThreshold5G = -80;
            RoamRetryInterval = 20;
          };
        };
  };

  # Leviathan executes ARM64 cross-compilation derivations on its x86_64 build platform.
  nix.buildMachines = lib.mkAfter [
    {
      protocol = "ssh-ng";
      hostName = leviathanBuilderHost;
      systems = [ "x86_64-linux" ];
      maxJobs = leviathanBuilderMaxJobs;
      speedFactor = leviathanBuilderSpeedFactor;
      supportedFeatures = [
        "benchmark"
        "big-parallel"
        "kvm"
        "nixos-test"
      ];
      sshUser = "brittonr";
      sshKey = leviathanBuilderSshKey;
    }
  ];

  programs.ssh.knownHosts.leviathan = {
    hostNames = [ leviathanBuilderHost ];
    publicKey = leviathanBuilderHostKey;
  };

  boot = {
    kernelPackages = pkgs.linuxPackages;
    supportedFilesystems = [ "zfs" ];
    # Reserve enough prefetchable MMIO for the AS02MC04 FPGA's 512 MiB BAR
    # when it appears through the USB4 hot-plug bridge after boot.
    kernelParams = [
      "pci=realloc=on,hpmmioprefsize=${usb4PciePrefetchWindow}"
      "mem_sleep_default=s2idle"
    ];
    # Expose the Strix Halo Ryzen AI/XDNA NPU as /dev/accel/accel*.
    kernelModules = [
      amdNpuKernelModule
      "kvm-amd"
    ];
  };

  hardware.sensor.iio.enable = true;
  # The existing BAP roles require BlueZ experimental APIs and ISO sockets.
  hardware.bluetooth.settings.General = {
    Experimental = true;
    KernelExperimental = "6fbaf188-05e0-496a-9885-d6ddfdb4e03e";
  };

  # Keep the integrated Radeon GPU as the display owner. The NVIDIA open
  # module binds to the hot-plugged RTX 5080 when the USB4 PCIe link appears.
  hardware.nvidia = {
    modesetting.enable = true;
    powerManagement.enable = true;
    powerManagement.finegrained = false;
    open = true;
    nvidiaSettings = true;
    package = config.boot.kernelPackages.nvidiaPackages.vulkan_beta;
  };

  services = {
    # r[impl onix.backup.no_local_snapshots]
    # Clan's core module enables ZFS auto-snapshots on every machine. Keep no
    # local retention: the local window filled zroot/home and pinned deleted
    # data. Off-machine copies come from Borg (aspen1) and the encrypted
    # Restic archives on Drive.
    zfs.autoSnapshot.enable = lib.mkForce false;

    asusd.enable = true;

    # Stock EEVDF scheduling, as on britton-desktop. On 2026-11-30 this
    # kernel (6.18.60) under scx_bpfland warned in pick_task_scx, starved
    # softirqs and hit "kernel BUG at kernel/sched/core.c:6962" about 1.5 min
    # after the molten-vm-a3-1 KVM guest started, and the host rebooted
    # (pstore Oops records). aspen1 runs the same guest under bpfland on 7.3.
    scx-loader.enable = false;

    # r[impl onix.aspen3.earwig.session]
    # r[impl onix.aspen3.earwig.super_alt]
    earwig = {
      enable = true;
      # Add no udev rule: brittonr's input group already lets earwig read the
      # keyboards, and without uinput it can never sit in the input path.
      keyboardAccess = false;
      settings.hotkey = {
        # Super+Alt, no other key: hold to talk; a quick tap records until the
        # next press. A third key while they are down (a Mod+Alt binding)
        # discards the recording at once.
        key = "Super+Alt";
        mode = "hold-or-toggle";
        # Watch only: apps and niri still see both keys; no keyboard grab.
        block = false;
        portal = false;
      };
    };

    # Hardware keys need the package's screen/keyboard brightness udev permissions.
    udev.packages = [ pkgs.brightnessctl ];
    fwupd.enable = true;

    meshtop = {
      enable = true;
      viewerId = "e4595bca7f97787646d6da8b3eab21f02e88d56759b9ac73d3a2f05c3932af51";
    };

    xserver.videoDrivers = lib.mkAfter [ "nvidia" ];

    # The GZ302EAC owns its display through the integrated Radeon 8060S;
    # a hot-plug NVIDIA eGPU does not require an internal GPU mux daemon.
    supergfxd.enable = false;

    # Enable Thunderbolt/USB4 authorization for user-security domains.
    hardware.bolt.enable = true;

    # Keep aspen3's touchpad palm-safe outside Niri too.
    libinput.touchpad.tapping = lib.mkForce touchpadTapToClick;

    # Windows Hello-style face authentication using the built-in IR camera.
    # Preserve password fallback and select the IR capture interface by identity.
    howdy = {
      enable = true;
      control = "sufficient";
      settings.video.device_path = irCameraDevice;
    };
    linux-enable-ir-emitter = {
      enable = true;
      device = lib.removePrefix "dev-" (utils.escapeSystemdPath irCameraDevice);
    };

    # Bridge the tablet accelerometer through iio-sensor-proxy into Niri.
    iio-niri.enable = true;

    # r[onix.aspen3.power.lid]
    # Keep AC-powered remote inference and model pulls reachable. Battery lid
    # close retains logind's default suspend behavior for normal mobile use.
    logind.settings.Login = {
      HandleLidSwitchDocked = "ignore";
      HandleLidSwitchExternalPower = "ignore";
    };

    # Launch the upstream session from the same pinned package used by the
    # Home Manager compositor service, not a possibly stale user profile.
    greetd.settings.default_session.command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd ${niriPackage}/bin/niri-session";

    pipewire.wireplumber.extraConfig = {
      "10-bluez-audio-quality" = {
        "monitor.bluez.properties" = {
          "bluez5.roles" = bluetoothAudioRoles;
          "bluez5.codecs" = bluetoothAudioCodecs;
          "bluez5.enable-sbc-xq" = true;
          "bluez5.hfphsp-backend" = "native";
        };
      };
      "11-bluez-ldac-quality" = {
        "monitor.bluez.rules" = [
          {
            matches = [
              {
                "device.name" = "~bluez_card.*";
              }
            ];
            actions.update-props."bluez5.a2dp.ldac.quality" = ldacQualityMode;
          }
        ];
      };
    };
  };

  # Preserve the ASUS mic-mute key mapping previously supplied by the GV302X module.
  services.udev.extraHwdb = ''
    evdev:name:*:dmi:bvn*:bvr*:bd*:svnASUS*:pn*:*
    KEYBOARD_KEY_ff31007c=f20
  '';

  # udev rules for ROCm/vLLM and XDNA NPU access, matching the Strix Halo builder hosts.
  services.udev.extraRules = ''
    SUBSYSTEM=="kfd", GROUP="${renderGroup}", MODE="${hardwareAccessMode}"
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", GROUP="${renderGroup}", MODE="${hardwareAccessMode}"
    SUBSYSTEM=="drm", KERNEL=="renderD[0-9]*", GROUP="${renderGroup}", MODE="${hardwareAccessMode}"
    SUBSYSTEM=="accel", KERNEL=="accel[0-9]*", GROUP="${renderGroup}", MODE="${hardwareAccessMode}"

    # FTDI USB serial adapters (idVendor 0403) for non-root access.
    SUBSYSTEM=="usb", ATTRS{idVendor}=="0403", MODE="0664", GROUP="dialout"

    # Publish the stable IR capture alias as a systemd device for emitter ordering.
    SUBSYSTEM=="video4linux", ENV{ID_PATH}=="pci-0000:c4:00.4-usb-0:1:1.2", ATTR{index}=="0", TAG+="systemd"

    # The detachable cover is internal despite its USB connection; libinput
    # otherwise disables disable-while-typing and integrated-touchpad handling.
    ACTION=="add|change", SUBSYSTEM=="input", ENV{ID_INPUT_TOUCHPAD}=="1", ATTRS{idVendor}=="0b05", ATTRS{idProduct}=="1a30", ENV{ID_INPUT_TOUCHPAD_INTEGRATION}="internal"

    # Keep the internal ELAN9008 touchscreen armed as a suspend wake source so
    # firmware-level tap-to-wake works when supported.
    ACTION=="add|change", SUBSYSTEM=="i2c", KERNEL=="${touchScreenI2cDevice}", TEST=="power/wakeup", ATTR{power/wakeup}="enabled"

    # The DEG2 bridge can become authorized before Linux scans its downstream
    # PCIe buses. Ask systemd to run the bounded rescan after authorization.
    ACTION=="add|change", SUBSYSTEM=="thunderbolt", ATTR{authorized}=="1", TAG+="systemd", ENV{SYSTEMD_WANTS}+="usb4-pci-rescan.service"
  '';

  # XDNA maps a locked heap; PAM's memlock unit is KiB.
  security.pam.loginLimits = [
    {
      domain = amdNpuUser;
      type = "-";
      item = "memlock";
      value = toString (amdNpuMemlockBytes / 1024);
    }
  ];

  systemd = {
    services = {
      # Preserve the user session while installing its higher hard limit.
      "user@${toString config.users.users.${amdNpuUser}.uid}" = {
        overrideStrategy = "asDropin";
        restartIfChanged = false;
        serviceConfig.LimitMEMLOCK = toString amdNpuMemlockBytes;
      };

      usb4-pci-rescan = {
        description = "Rescan PCIe after USB4 authorization";
        after = [ "bolt.service" ];
        wants = [ "bolt.service" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig.Type = "oneshot";
        script = ''
          ${pkgs.coreutils}/bin/sleep ${toString usb4PciRescanDelaySeconds}
          ${pkgs.coreutils}/bin/printf '1\n' > ${pciRescanPath}
        '';
      };

      c0sd-sysfs-perms = {
        description = "Allow c0sd group to soft-cycle SD host controller";
        wantedBy = [ "multi-user.target" ];
        serviceConfig.Type = "oneshot";
        script = ''
          ${pkgs.coreutils}/bin/chgrp ${c0sdGroup} ${sdhciPciDriverPath}/bind ${sdhciPciDriverPath}/unbind
          ${pkgs.coreutils}/bin/chmod ${sdhciDriverControlMode} ${sdhciPciDriverPath}/bind ${sdhciPciDriverPath}/unbind
        '';
      };

      # r[impl onix.aspen3.serial_console.no_getty]
      # The kernel command line names console=ttyS0,115200, so systemd's getty
      # generator starts a login on ttyS0. The GZ302 has no UART: agetty exits
      # with "/dev/ttyS0: not a tty" and restarted over 11,000 times in ten days,
      # flooding the journal. Masking it leaves the tty0 console untouched.
      "serial-getty@ttyS0".enable = false;
    };

    slices.${radicleDesktopUserSliceName}.sliceConfig.SocketBindDeny = radicleManagedNodeBindRule;
  };

  # Let native loaders discover installed 64/32-bit AMD and optional NVIDIA drivers.
  # Null removes inherited global overrides; validation remains opt-in per program.
  environment.variables = {
    VK_ICD_FILENAMES = lib.mkForce null;
    VK_DRIVER_FILES = lib.mkForce null;
    VK_INSTANCE_LAYERS = lib.mkForce null;
    VK_LAYER_PATH = lib.mkForce null;
    AMD_VULKAN_ICD = lib.mkForce null;
    OCL_ICD_VENDORS = lib.mkForce null;
    HSA_OVERRIDE_GFX_VERSION = lib.mkForce null;
  };

  users.groups.${c0sdGroup}.members = [ "brittonr" ];
  users.users.brittonr.extraGroups = [
    renderGroup
    "video"
  ];
  users.users.brittonr.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICmUkgxD4TMuj6NNzwv3Vns70Zj7EmMWVgTYVp89LPDu herdr-mobile"
  ];

  home-manager.users.brittonr = {
    # Primary terminal emulator on aspen3: Rio (GPU-accelerated, OP-XY OLED
    # palette, Plain mode with Rex as the sole multiplexer). Kitty stays
    # installed as a fallback during transition.
    apps.terminal = {
      name = "rio";
      command = "${pkgs.rio}/bin/rio";
      appId = "(^|\\.)[Rr]io";
    };

    systemd.user.settings.Manager.DefaultLimitMEMLOCK = toString amdNpuMemlockBytes;

    # r[impl onix.aspen3.power.idle]
    # aspen3 is the portable daily driver: dim, then power off the displays,
    # and suspend after the idle timeout only on battery. On AC or USB-C
    # power it stays reachable for remote builds, Slurm jobs and inference.
    onix.idle.suspend = {
      enable = true;
      onBatteryOnly = true;
    };

    # r[impl onix.aspen3.idle.lock]
    # The tablet travels: lock the session when the displays power off.
    onix.idle.lock.enable = true;

    # ptyZZZ web terminal: server-side-emulated shells streamed as HTML over
    # SSE. ptyZZZ runs the ptys, http-nu (nixpkgs) serves the page and the
    # single /sse connection, nushell is the service closure the spawner uses.
    home.packages = with pkgs; [
      # r[impl onix.agentaps.install]
      agentaps
      # r[impl onix.aspen3.npu.runtime]
      amd-xdna-runtime
      easyeffects
      evtest
      helvum
      herdrAppPackage
      libinput
      libwacom
      pwvucontrol
      qpwgraph
      radicleDesktopPackage
      rexRunePackage
      rnote
      wev
      xournalpp
      ptyzzz
      http-nu
      nushell
    ];

    systemd.user.services.ptyzzz-web = {
      Unit = {
        Description = "ptyZZZ web terminal (http-nu + server-side ptys)";
        After = [ "network.target" ];
      };
      Service = {
        Type = "simple";
        ExecStart = lib.concatStringsSep " " [
          "${pkgs.http-nu}/bin/http-nu"
          "--datastar"
          "--services"
          "--store %h/.local/state/ptyzzz/store"
          "${ptyzzzListenAddress}:5111"
          "${ptyzzzServeEnv}/share/ptyzzz/serve.nu"
        ];
        Restart = "on-failure";
        RestartSec = 2;
        ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/.local/state/ptyzzz/store";
        # serve.nu resolves `ptyZZZ` via PATH, and the xs service closures
        # spawn `ptyZZZ` and `nu` by name. Keep the system profile appended
        # so the interactive shells have the usual commands.
        Environment = "PATH=${
          lib.makeBinPath [
            ptyzzzPackage
            pkgs.nushell
          ]
        }:/run/current-system/sw/bin";
      };
      Install.WantedBy = [ "default.target" ];
    };

    home.sessionVariables = {
      RAD_HOME = radicleDesktopHome;
      RAD_SOCKET = radicleDesktopSocket;
      TERMINAL = "${pkgs.rio}/bin/rio";
    };

    programs.mpv.config."volume-max" = lib.mkForce mpvVolumeMaxPercent;
  };

  environment.systemPackages = with pkgs; [
    alsa-utils
    branchfs
    lm_sensors
    nvme-cli
    pciutils
    opentofu
    smartmontools
    # Keep the wrapped Herdr base on the accepted llm-agents provider so the
    # interactive terminal gets the same plugin set as britton-desktop.
    # r[impl onix.aspen3.herdr.wrapper.install]
    herdr
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-deploy
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-worktree-gc

    # Antigravity keeps one Google account per profile, and its bundled
    # language_server scopes the credential through
    # $XDG_CONFIG_HOME/antigravity/credential-user-scope. A separate
    # --user-data-dir alone isolates cookies but shares that scope, so the
    # second window still resolved to the first account. Give it both.
    (writeShellScriptBin "antigravity-second" ''
      profile="$HOME/.antigravity-second"
      mkdir -p -m 700 "$profile/data" "$profile/config"
      export XDG_CONFIG_HOME="$profile/config"
      exec ${
        inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-hub
      }/bin/antigravity \
        --user-data-dir="$profile/data" "$@"
    '')
    (makeDesktopItem {
      name = "antigravity-second";
      desktopName = "Antigravity (second account)";
      comment = "Antigravity with an isolated profile directory";
      exec = "antigravity-second %U";
      icon = "antigravity";
      categories = [ "Development" ];
      startupWMClass = "Antigravity";
    })
  ];
}
