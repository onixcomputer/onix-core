# OnixOS systemd-host inventory for britton-mac-pro (native Apple Silicon
# M2 Ultra J180d, aarch64-linux, 24 cores, 189 GiB RAM, 100.106.23.67,
# Asahi Linux 7.3.7).
#
# Services wired for 100% OnixOS parity with machines/britton-mac-pro:
#   - onixos-host-base (live GPT PARTUUIDs, Asahi 7.3.7 kernel, Apple NVMe
#     flush_interval=0, GRUB EFI/BOOT with grub-recovery.cfg fallback)
#   - host-common, zram, users, sshd, tailscale, rex
#   - apple-silicon-vendorfw (early-boot /boot/vendorfw/firmware.cpio ->
#     /lib/firmware/vendor tmpfs + 4096 KiB Apple NVMe read-ahead & queue policy)
#   - wpa-supplicant (backup Wi-Fi wld0 at metric 1025 via
#     /var/lib/mac-pro-backup-wifi/wpa_supplicant.conf)
#   - mac-pro-mlx-serve (Honeykrisp Vulkan MLX OpenAI inference server on
#     127.0.0.1:13305, static mlx-serve 992:989 + render 303)
#   - mesh-llm (joiner on 100.106.23.67:47916 backed by mac-pro-mlx-serve.service)
#
# Pre-cutover checklist before running `onix build britton-mac-pro`:
#   1. Land Track M1 in onix-modules (aarch64 Image + GRUB EFI/BOOT + esp_uuid +
#      fallback_config + optional microcode-amd on aarch64) and bump flake.lock.
#   2. Provision sops age key on britton-mac-pro (`/var/lib/sops-nix/key.txt`)
#      and commit `sops/machines/britton-mac-pro/key.json`, then wire
#      `age_public_key` below and re-encrypt per-machine/shared secrets.
#   3. Free space on `/boot` (currently 413M/476M used, 64M free) before
#      staging OnixOS generations alongside `/boot/EFI/BOOT/grub-recovery.cfg`.
#   4. Build `aarch64-linux` `onix` and `mantle` binaries natively on
#      britton-mac-pro.
#
#   onix build britton-mac-pro --inventory onixos/host/britton-mac-pro-inventory.ncl \
#     --lib <onixos>/lib --services <onixos>/modules --services onixos/services --json
fun onix =>
  let core = (import "../../inventory/core/machines.ncl").machines.britton-mac-pro in
  let on_mac_pro = fun instances =>
    instances
    |> std.record.map (fun _instance definition =>
      std.record.update
        "roles"
        (
          definition.roles
          |> std.record.map (fun _role placement =>
            (std.record.remove "tags" placement) & { machines = ["britton-mac-pro"] }
          )
        )
        definition
    )
  in
  let host_root_keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
  ]
  in
  let brittonr = {
    uid = 1555,
    group = "brittonr",
    shell = "/run/current-system/sw/bin/fish",
    groups = ["wheel", "video", "render", "audio", "input", "dialout", "disk"],
    openssh.authorized_keys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
    ],
  }
  in
  let mac_pro_instances = {
    host-base = {
      service = "onixos-host-base",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          hostname = "britton-mac-pro",
          domain = "clan",
          timezone = "America/New_York",
          # Live Apple SSD AP8192Z GPT PARTUUIDs (nvme0n1p6 root, nvme0n1p4 ESP).
          root_device = "/dev/disk/by-partuuid/4e583a4c-4e39-43a7-ae98-0cc848ab3f84",
          root_fs_type = "ext4",
          filesystems = [
            {
              device = "/dev/disk/by-partuuid/bf543ab3-cba7-40a6-bde2-15ac314e94d4",
              mount_point = "/boot",
              fs_type = "vfat",
              options = "umask=0077",
            },
            {
              device = "tmpfs",
              mount_point = "/run/mac-pro-ram-builds",
              fs_type = "tmpfs",
              options = "nofail,nosuid,nodev,size=24G,nr_inodes=524288,mode=0711,huge=never",
              pass = 0,
            },
            {
              device = "tmpfs",
              mount_point = "/run/mac-pro-mmap-scratch",
              fs_type = "tmpfs",
              options = "noauto,nosuid,nodev,noexec,size=8G,nr_inodes=4096,mode=0711,huge=within_size",
              pass = 0,
            },
          ],
          # Apple Silicon m1n1 -> U-Boot -> GRUB AA64 chain at /boot/EFI/BOOT/grub.cfg
          # preserving /boot/EFI/BOOT/grub-recovery.cfg as rescue submenu.
          # Track M1 in onix-modules consumes grub_dir, fallback_config, esp_uuid,
          # and kernel_image ("Image") when assembling aarch64-linux generations.
          boot_loader = {
            kind = 'grub,
            esp = "/boot",
            grub_dir = "EFI/BOOT",
            fallback_config = "grub-recovery.cfg",
            esp_uuid = "08D3-19F8",
            kernel_image = "Image",
            timeout = 7,
            generations = 2,
            commit = { enable = true, remote_ack = true, timeout = 300, interval = 5 },
          },
          kernel_version = "7.3.7",
          firmware = 'none,
          console = ["tty0"],
          kernel_params = [
            "earlycon",
            "boot.shell_on_fail",
            "nvme_apple.flush_interval=0",
            "loglevel=4",
            "lsm=landlock,yama,bpf",
            "panic=0",
            "plymouth.enable=0",
            "systemd.show_status=1",
            "rd.systemd.show_status=1",
          ],
          initrd_modules = ["nvme-apple", "nvme", "ext4"],
          kernel_modules = [
            "apple_avd",
            "apple_dart",
            "appledrm",
            "asahi",
            "atlantic",
            "atkbd",
            "brcmfmac",
            "cpufreq_schedutil",
            "hci_bcm4377",
            "loop",
            "macsmc_hwmon",
            "r8152",
            "tcp_bbr",
            "tun",
            "zram",
          ],
          # Wired 10GbE (end0/end1) and USB Ethernet (enu1u4) stay primary via
          # networkd DHCP (default metric 1024); backup Wi-Fi wld0 is configured
          # by wpa-supplicant with route_metric = 1025.
          dhcp_match = ["end0", "end1", "enu*"],
          nss_hosts = ["mymachines", "mdns4_minimal", "[NOTFOUND=return]", "resolve", "[!UNAVAIL=return]", "files", "myhostname", "dns"],
          root_authorized_keys = host_root_keys,
        },
      },
    },

    host-common = {
      service = "host-common",
      roles.host.machines = ["britton-mac-pro"],
    },

    zram = {
      service = "zram",
      roles.host.machines = ["britton-mac-pro"],
    },

    rex = {
      service = "rex",
      roles.host.machines = ["britton-mac-pro"],
    },

    apple-silicon-vendorfw = {
      service = "apple-silicon-vendorfw",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          cpio_path = "/boot/vendorfw/firmware.cpio",
          esp_mount_point = "/boot",
          target_dir = "/lib/firmware/vendor",
          use_tmpfs = true,
          set_firmware_class_path = false,
          nvme_tuning_enable = true,
          nvme_device_path = "/dev/disk/by-path/platform-234bcc0000.nvme-nvme-1",
          nvme_read_ahead_kib = 4096,
          nvme_scheduler = 'none,
          nvme_wbt_lat_usec = 0,
          nvme_flush_interval = 0,
          nvme_udev_rule_enable = true,
        },
      },
    },

    wpa-supplicant-wld0 = {
      service = "wpa-supplicant",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          interface = "wld0",
          config_path = "/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf",
          driver = 'nl80211,
          networkd_dhcp = true,
          route_metric = 1025,
          udev_tag_systemd = true,
        },
      },
    },

    mac-pro-mlx-serve = {
      service = "mac-pro-mlx-serve",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          user = "mlx-serve",
          group = "mlx-serve",
          uid = 992,
          gid = 989,
          render_gid = 303,
          state_dir = "/var/lib/mac-pro-mlx-serve",
          environment_file = "/var/lib/mac-pro-mlx-serve/override.env",
          environment_file_optional = true,
          gpu_render_node = "/dev/dri/renderD128",
          gpu_render_by_path = "/dev/dri/by-path/platform-406400000.gpu-render",
          vulkan_icd_path = "/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json",
        },
      },
    },

    mesh-llm-private-inference = {
      service = "mesh-llm",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          mode = "joiner",
          mesh_nodes = {
            aspen1 = "seed",
            aspen2 = "joiner",
            aspen3 = "joiner",
            britton-desktop = "joiner",
            britton-mac-pro = "joiner",
          },
          endpoint_url = "http://127.0.0.1:13305/v1",
          research_mode = "disabled",
          proxy_activation_model = "Qwen3-0.6B-Q4_K_M",
          proxy_activation_context_size = 512,
          api_port = 9337,
          console_port = 3131,
          mesh_bind_address = "100.106.23.67",
          mesh_port = 47916,
          mesh_name = "onix-private-inference",
          node_name = "britton-mac-pro",
          backend_unit = "mac-pro-mlx-serve.service",
          backend_externally_managed = false,
        },
      },
    },
  }
  in
  {
    machines
      | { _ : onix.Machine }
      | onix.NameMatchesKey
      = {
        britton-mac-pro = {
          name = "britton-mac-pro",
          system = core.system,
          class = 'onixos,
          tags = core.tags,
          addresses.lan = core.addresses.lan,
          deploy.targetHost = core.deploy.targetHost,
          # Pending pre-cutover sops age key provisioning: generate
          # /var/lib/sops-nix/key.txt on britton-mac-pro, save the public key
          # to sops/machines/britton-mac-pro/key.json, and wire age_public_key.
          onixos = {
            runtime = 'systemd_host,
            host = {
              package_index = "britton-mac-pro-packages.json",
              secrets_dir = "../secrets",
            },
          },
        },
      },

    instances
      | { _ : onix.Instance }
      =
        on_mac_pro (
          (import "../instances/users.ncl")
          & (import "../instances/sshd.ncl")
          & (import "../instances/tailscale.ncl")
        )
        & { user-brittonr.roles.default.settings = brittonr }
        & mac_pro_instances,
  }
