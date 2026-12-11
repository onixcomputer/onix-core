# OnixOS systemd-host inventory for britton-mac-pro (native Apple Silicon
# M2 Ultra J180d, aarch64-linux, 24 cores, 189 GiB RAM, 100.106.23.67,
# Asahi Linux 7.3.7).
#
# Services wired for native aarch64-linux OnixOS with ZERO Clan `vars/`
# dependencies (no SOPS age key or `secrets_dir` required — all runtime secrets
# stream from Aspen Vault via `onix-creds-agent.socket`):
#   - onixos-host-base (live GPT PARTUUIDs, Asahi 7.3.7 Image kernel,
#     apple_silicon linux-firmware, GRUB EFI/BOOT with grub-recovery.cfg fallback)
#   - host-common, zram, sshd (without Clan openssh-keys artifacts), rex
#   - onix-creds-agent (AF_UNIX credential broker backed by Aspen Vault with
#     local `/var/lib/onix-creds-agent/sealing.key` — zero Clan `vars/` artifacts)
#   - user-brittonr (users.ncl in `credentials_mode = 'socket`)
#   - br-tailnet (tailscale.ncl in `credentials_mode = 'socket`)
#   - apple-silicon-vendorfw (early-boot /boot/vendorfw/firmware.cpio ->
#     /lib/firmware/vendor tmpfs + 4096 KiB Apple NVMe read-ahead & queue policy
#     + nvme_apple.flush_interval=0)
#   - wpa-supplicant (backup Wi-Fi wld0 at metric 1025 via
#     /var/lib/mac-pro-backup-wifi/wpa_supplicant.conf)
#   - mac-pro-mlx-serve (Honeykrisp Vulkan MLX OpenAI inference server on
#     127.0.0.1:13305, static mlx-serve 992:989 + render 303)
#   - mesh-llm (joiner on 100.106.23.67:47916 backed by mac-pro-mlx-serve.service,
#     `credentials_mode = 'socket` loading invite credentials via `onix-creds-agent.socket`)
#
# Build natively on britton-mac-pro:
#   onix build britton-mac-pro --inventory onixos/host/britton-mac-pro-inventory.ncl \
#     --lib <onixos>/lib --services <onixos>/modules --services onixos/services --json
fun onix =>
  let core = (import "../../inventory/core/machines.ncl").machines.britton-mac-pro in
  let host_root_keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
  ]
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
          # OnixResearch/onixos@2f642596 consumes grub_dir, fallback_config, and
          # esp_uuid in boot_loader, and top-level kernel_image = "Image".
          boot_loader = {
            kind = 'grub,
            esp = "/boot",
            grub_dir = "EFI/BOOT",
            fallback_config = "grub-recovery.cfg",
            esp_uuid = "08D3-19F8",
            timeout = 7,
            generations = 2,
            commit = { enable = true, remote_ack = true, timeout = 300, interval = 5 },
          },
          kernel_version = "7.3.7",
          kernel_image = "Image",
          firmware = 'apple_silicon,
          console = ["tty0"],
          kernel_params = [
            "earlycon",
            "boot.shell_on_fail",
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

    sshd = {
      service = "sshd",
      roles = {
        server = {
          machines = ["britton-mac-pro"],
          settings = {
            certificate.enable = false,
          },
        },
        client = {
          machines = ["britton-mac-pro"],
          settings = {
            certificate.search_domains = ["local"],
          },
        },
      },
    },

    rex = {
      service = "rex",
      roles.host.machines = ["britton-mac-pro"],
    },

    # AF_UNIX credential broker backed by Aspen Vault (aspen1 Tailscale primary
    # + local loopback standby fallback). Native aarch64-linux standalone
    # minimal-TCB Shamir+UKI `aspen-vault` binary (aspen@834723235) is built on
    # britton-mac-pro and pinned on aspen1 Harmonia at:
    #   /nix/store/c1rylyzvyrkcghakgkhr5smn1fn0qc5x-aspen-vault-0.1.0-834723235-aarch64/bin/aspen-vault
    onix-creds-agent = {
      service = "onix-creds-agent",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          machine_name = "britton-mac-pro",
          vault_endpoints = [
            "http://100.100.103.95:8443",
            "http://127.0.0.1:8443",
          ],
          sealing_key_file = "/var/lib/onix-creds-agent/sealing.key",
          mappings = [
            {
              unit = "user-password-brittonr.service",
              credential_name = "user-password-hash",
              scope = "machine:britton-mac-pro",
              artifact = "user-password-brittonr",
              file = "user-password-hash",
            },
            {
              unit = "tailscaled-autoconnect.service",
              credential_name = "tailscale-auth-key",
              scope = "shared",
              artifact = "tailscale-br-tailnet",
              file = "auth_key",
            },
            {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen1",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen1",
            },
            {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen2",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen2",
            },
            {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen3",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen3",
            },
            {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-britton-desktop",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "britton-desktop",
            },
          ],
        },
      },
    },

    user-brittonr = {
      service = "users",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          user = "brittonr",
          uid = 1555,
          group = "brittonr",
          shell = "/run/current-system/sw/bin/fish",
          groups = ["wheel", "networkmanager", "video", "audio", "input", "kvm", "dialout", "disk"],
          openssh.authorized_keys.keys = host_root_keys,
          credentials_mode = 'socket,
        },
      },
    },

    br-tailnet = {
      service = "tailscale",
      roles.peer = {
        machines = ["britton-mac-pro"],
        settings = {
          enable_ssh = true,
          exit_node = false,
          enable_host_aliases = true,
          credentials_mode = 'socket,
        },
      },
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
          credentials_mode = 'socket,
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
          onixos = {
            runtime = 'systemd_host,
            host = {
              package_index = "britton-mac-pro-packages.json",
            },
          },
        },
      },

    instances
      | { _ : onix.Instance }
      = mac_pro_instances,
  }
