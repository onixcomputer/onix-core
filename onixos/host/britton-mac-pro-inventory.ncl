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
          # Live Apple SSD AP8192Z filesystem UUIDs (nvme0n1p6 ext4 root,
          # nvme0n1p4 vfat ESP). Using by-uuid so onixos-initrd's busybox
          # findfs resolves root without udev.
          root_device = "/dev/disk/by-uuid/43bdc768-b4cf-4fec-9acd-a94d141951f2",
          root_fs_type = "ext4",
          filesystems = [
            {
              device = "/dev/disk/by-uuid/08D3-19F8",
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
          # preserving /boot/EFI/BOOT/grub-clan-pre-onixos.cfg (working Clan gen-200
          # linux-asahi-7.3.7 with Tailscale + Wi-Fi + fixed end0) as rollback entry.
          boot_loader = {
            kind = 'grub,
            esp = "/boot",
            grub_dir = "EFI/BOOT",
            fallback_config = "grub-clan-pre-onixos.cfg",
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
          initrd_modules = ["apple-dart", "nvme-apple", "nvme", "ext4", "macsmc-reboot"],
          kernel_modules = [
            "apple_dart",
            "appledrm",
            "asahi",
            "atlantic",
            "atkbd",
            "loop",
            "macsmc_hwmon",
            "r8152",
            "tcp_bbr",
            "tun",
            "zram",
          ],
          # Wired 10GbE (end0/end1/enp*) and USB Ethernet (enu*) stay primary via
          # networkd DHCP (default metric 1024); backup Wi-Fi wld0 is configured
          # by wpa-supplicant with route_metric = 1025.
          dhcp_match = ["en*", "eth*"],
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
            host_keys.ed25519_path = "/etc/ssh/ssh_host_ed25519_key",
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

    onixos-gc = {
      service = "onixos-gc",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          schedule = "daily",
          disk_guard_interval = "*:0/15",
          keep_generations = 3,
          min_free_gb = 20,
          max_disk_used_pct = 85,
          journal_vacuum_size = "200M",
        },
      },
    },

    onixos-boot-bless = {
      service = "onixos-boot-bless",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          runtime_watchdog_sec = "60s",
          reboot_watchdog_sec = "2min",
          kexec_watchdog_sec = "2min",
          required_units = ["sshd.service", "tailscaled.service"],
          grub_dir = "/boot/EFI/BOOT",
          min_free_mb = 1024,
          critical_used_pct = 95,
          auto_rollback_on_failure = true,
          max_rollback_attempts = 1,
        },
      },
    },

    onixos-rescue-iroh = {
      service = "onixos-rescue-iroh",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          enable = false,
          bind_addr = "192.168.1.52",
          lan_interface = "end0",
          open_firewall = false,
        },
      },
    },

    mantle-fleet = {
      service = "mantle-fleet",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          uid = 1555,
          home = "/home/brittonr",
          cas_http_enable = true,
          cas_bind_address = "127.0.0.1",
          cas_iroh_bind_address = "192.168.1.52",
          cas_iroh_interface = "end0",
          cas_port = 7780,
          cas_iroh_port = 7781,
        },
      },
    },

    aspen-vault = {
      service = "aspen-vault",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          aspen_vault_bin = "/nix/store/z0wivkjwaaazf5cdc48pn5lsjmv380ch-aspen-vault-0.1.0-5be194086-aarch64/bin/aspen-vault",
          listen_addr = "127.0.0.1:8443",
          state_dir = "/var/lib/aspen-vault",
          kek_file = "/var/lib/aspen-vault/kek.key",
        },
      },
    },

    iroh-fleet = {
      service = "iroh-fleet",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          lan_interface = "end0",
          open_firewall = true,
          verify_kvm = false,
          peers = [
            {
              host = "britton-desktop",
              lan_ipv4 = "192.168.1.252",
              kiln_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
              mantle_endpoint_id = "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
              role = "coordinator+builder",
              raft_voter = true,
              verify_kvm = true,
              store_blobs_port = 9426,
              vault_alpn = "/onix/vault/1",
            },
            {
              host = "aspen1",
              lan_ipv4 = "192.168.1.239",
              kiln_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
              mantle_endpoint_id = "9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4",
              role = "voter+builder",
              raft_voter = true,
              verify_kvm = true,
              store_blobs_port = 9426,
              http_cas_port = 5000,
              vault_alpn = "/onix/vault/1",
            },
            {
              host = "aspen3",
              lan_ipv4 = "192.168.1.132",
              kiln_endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
              mantle_endpoint_id = "0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71",
              role = "voter+builder",
              raft_voter = true,
              verify_kvm = true,
              store_blobs_port = 9426,
              vault_alpn = "/onix/vault/1",
            },
            {
              host = "aspen2",
              lan_ipv4 = "192.168.1.130",
              kiln_endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
              mantle_endpoint_id = "666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17",
              role = "onixos+builder",
              raft_voter = false,
              verify_kvm = true,
              store_blobs_port = 9426,
              vault_alpn = "/onix/vault/1",
            },
            {
              host = "britton-mac-pro",
              lan_ipv4 = "192.168.1.52",
              kiln_endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
              mantle_endpoint_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
              role = "onixos+builder",
              raft_voter = false,
              verify_kvm = false,
              store_blobs_port = 9426,
              vault_alpn = "/onix/vault/1",
            },
          ],
        },
      },
    },

    onixos-converged = {
      service = "onixos-converged",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          enable = true,
          mode = "observe_only",
          kiln_bin = "/nix/store/dyrmmd47wp9s7q212bc2x5ivv1lmfvyv-kiln-0.1.0-834b857a-aarch64/bin/kiln",
          fleet_manifest_path = "/etc/kiln/iroh-fleet.json",
          iroh_secret_key_path = "/var/lib/kiln-fleet/iroh-secret.key",
          authority_keys = [
            "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
          ],
          gc_lock_file = "/nix/var/onixos/gc.lock",
          watermark_file = "/var/lib/onixos-converged/watermark.json",
          pending_switch_file = "/var/lib/onixos-converged/pending-switch.json",
          quorum_policy = "peer-health-majority",
          lan_interface = "end0",
          open_firewall = false,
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
