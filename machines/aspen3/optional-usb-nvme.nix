{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  mountPoint = "/mnt/usb4-nvme";
  filesystemUuid = "a47086f0-54df-4a9e-afec-94d06ad7e41b";
  mountUnit = "${utils.escapeSystemdPath mountPoint}.mount";
  storageTarget = "aspen3-usb-nvme.target";
  prepareService = "aspen3-usb-nvme-prepare";
  storageServices = [
    "rustfs"
    "kache-rustfs"
    "celld"
    "celld-site"
    "celld-site-storage-provision"
    "celld-site-ingress"
  ];
  # Reuse the actual service paths and identities, not a second inventory.
  storageDirectories =
    map
      (
        name:
        let
          service = config.systemd.services.${name}.serviceConfig;
        in
        {
          path = lib.head service.ReadWritePaths;
          user = service.User;
          group = service.Group;
        }
      )
      [
        "rustfs"
        "kache-rustfs"
      ];
  prepareStorage = pkgs.writeShellScript "aspen3-usb-nvme-prepare" ''
    set -eu
    if ! mount_options="$(${pkgs.util-linux}/bin/findmnt --noheadings --raw \
      --mountpoint ${lib.escapeShellArg mountPoint} --types ext4 \
      --source ${lib.escapeShellArg "UUID=${filesystemUuid}"} --output OPTIONS)"; then
      echo "Refusing storage initialization: the expected external NVMe is not mounted" >&2
      exit 1
    fi
    case ",$mount_options," in
      *,rw,*) ;;
      *) echo "Refusing storage initialization: external NVMe is not writable" >&2; exit 1 ;;
    esac
    case ",$mount_options," in
      *,ro,*|*,emergency_ro,*)
        echo "Refusing storage initialization: external NVMe is read-only or in emergency protection" >&2
        exit 1
        ;;
    esac
    ${lib.concatMapStringsSep "\n" (directory: ''
      ${pkgs.coreutils}/bin/install -d -m 0700 \
        -o ${lib.escapeShellArg directory.user} -g ${lib.escapeShellArg directory.group} \
        ${lib.escapeShellArg directory.path}
    '') storageDirectories}
  '';
in
{
  # r[impl onix.aspen3.nvme.optional]
  # Never automount or replay/check an optional, potentially unrecovered disk at boot.
  fileSystems.${mountPoint} = {
    device = "/dev/disk/by-uuid/${filesystemUuid}";
    fsType = "ext4";
    noCheck = true;
    options = [
      "noauto"
      "nofail"
      "x-systemd.device-timeout=5s"
    ];
  };

  # These application directories belong on the mounted NVMe, never on the
  # internal filesystem underneath an absent mount. Preparation owns them instead.
  systemd.tmpfiles.settings = {
    "10-rustfs" = lib.mkForce { };
    "10-kache-rustfs" = lib.mkForce { };
  };

  systemd.targets.aspen3-usb-nvme = {
    description = "Explicitly enabled Aspen3 external NVMe services";
    wants = map (name: "${name}.service") storageServices;
    requires = [
      mountUnit
      "${prepareService}.service"
    ];
    after = [
      mountUnit
      "${prepareService}.service"
    ];
    bindsTo = [ mountUnit ];
  };

  systemd.units.${mountUnit} = {
    overrideStrategy = "asDropin";
    text = ''
      [Unit]
      PartOf=${storageTarget}
    '';
  };

  # r[impl onix.aspen3.nvme.lifecycle]
  systemd.services =
    lib.genAttrs storageServices (name: {
      # Keep members static rather than newly enabled during generation changes;
      # the explicit target supplies the group startup dependencies.
      wantedBy = lib.mkForce [ ];
      requires = [ "${prepareService}.service" ];
      after = [
        mountUnit
        "${prepareService}.service"
      ]
      ++ lib.optional (name != "rustfs") "rustfs.service";
      bindsTo = [ mountUnit ];
      partOf = [ storageTarget ];
    })
    // {
      # r[impl onix.aspen3.nvme.fail_closed]
      ${prepareService} = {
        description = "Prepare application directories on the verified external NVMe";
        requires = [ mountUnit ];
        after = [ mountUnit ];
        bindsTo = [ mountUnit ];
        partOf = [ storageTarget ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = prepareStorage;
          ProtectSystem = "strict";
          # Pin the mounted filesystem in this service's namespace before checking
          # its identity and creating directories; never use the underlying root.
          ReadWritePaths = [ mountPoint ];
          PrivateMounts = true;
          NoNewPrivileges = true;
        };
      };
    };
}
