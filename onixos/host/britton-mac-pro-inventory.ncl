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
  let self_healing = import "../lib/self-healing-boot.ncl" in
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
          kernel_version = "7.3.0-21-1-ARCH",
          kernel_image = "Image",
          firmware = 'apple_silicon,
          console = ["tty0"],
          kernel_params
            | self_healing.KernelPanicAutoRebootParams
            = [
              "aurora.client_mem_limit_pct=90",
              "aurora.mem_limit_pct=90",
              "aurora.legacy_rx_util_min=1024",
              "aurora.compute_preempt=0",
              "transparent_hugepage=always",
              "earlycon",
              "boot.shell_on_fail",
              "loglevel=4",
              "lsm=landlock,yama,bpf",
              "panic=10",
              "plymouth.enable=0",
              "systemd.show_status=1",
              "rd.systemd.show_status=1",
            ],
          initrd_modules = ["apple-dart", "nvme-apple", "nvme", "ext4", "macsmc-reboot"],
          kernel_modules = [
            "apple_dart",
            "appledrm",
            "aurora",
            "ane_t6021",
            "atlantic",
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

    # AF_UNIX credential broker backed by local loopback Aspen Vault replica
    # (PRIMARY) with 4-peer direct-LAN Iroh `/onix/vault/1` failover (zero
    # Tailscale `100.100.103.95` SPOF).
    onix-creds-agent = {
      service = "onix-creds-agent",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          machine_name = "britton-mac-pro",
          # Safe zero-Tailscale cutover order: direct-LAN aspen1 HTTP first until
          # Track 1 catalog replication lands & parity is verified, then local
          # loopback standby, followed by pre-wired direct-LAN Iroh peers.
          vault_endpoints = [
            "http://192.168.1.239:8443",
            "http://127.0.0.1:8443",
            "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444",
            "iroh://1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94@192.168.1.239:8444",
            "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444",
            "iroh://7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa@192.168.1.130:8444",
          ],
          sealing_key_file = "/var/lib/onix-creds-agent/sealing.key",
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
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
          cpu_affinity = "4-11 16-23",
        },
      },
    },

    noble-mantle-relocate = {
      service = "noble-mantle-relocate",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {},
      },
    },

    noble-qwen3-serve = {
      service = "noble-qwen3-serve",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          bind_addr = "127.0.0.1:13306",
          model_id = "noble/qwen3-4b-4bit",
          max_seq = 4096,
          kv_quant = "q4",
        },
      },
    },

    noble-qwen3-coder-30b-serve = {
      service = "noble-qwen3-serve",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          model_dir = "/var/lib/noble-qwen3-serve/models/qwen3-coder-30b-a3b-4bit",
          noble_draft_model = "noble/qwen3-coder-30b-eagle3",
          spec_draft_k = 3,
          bind_addr = "127.0.0.1:13307",
          model_id = "noble/qwen3-coder-30b-a3b-4bit",
          max_seq = 4096,
          kv_quant = "q4",
        },
      },
    },

    noble-deepseek-v2-serve = {
      service = "noble-qwen3-serve",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          model_dir = "/var/lib/noble-qwen3-serve/models/deepseek-coder-v2-lite-4bit",
          bind_addr = "127.0.0.1:13308",
          model_id = "noble/deepseek-coder-v2-lite-4bit",
          max_seq = 4096,
          kv_quant = "q4",
        },
      },
    },

    noble-nemotron-3-5-super-serve = {
      service = "noble-qwen3-serve",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          model_dir = "/var/lib/noble-qwen3-serve/models/nemotron-3.5-super-120b-a12b-4bit",
          bind_addr = "127.0.0.1:13309",
          model_id = "noble/nemotron-3.5-super-120b-a12b-4bit",
          max_seq = 8192,
          kv_quant = "q4",
        },
      },
    },

    noble-rwkv7-13b-serve = {
      service = "noble-qwen3-serve",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          model_dir = "/var/lib/noble-qwen3-serve/models/rwkv7-g1n-13.3b-4bit",
          bind_addr = "127.0.0.1:13310",
          model_id = "noble/rwkv7-g1n-13.3b-4bit",
          max_seq = 8192,
          kv_quant = "fp32",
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
          fallback_join_tokens = [
            {
              name = "invite-britton-desktop-local",
              path = "/var/lib/mac-pro-mesh-llm/invite-britton-desktop",
            },
          ],
          endpoint_url = "http://127.0.0.1:13305/v1",
          extra_endpoints = {
            "noble-qwen3" = "http://127.0.0.1:13306/v1",
            "noble-30b" = "http://127.0.0.1:13307/v1",
            "noble-ds" = "http://127.0.0.1:13308/v1",
          },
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
          enable = true,
          rescue_source_bin = "/nix/store/ma1x2gqc1n6pyz33a4g8vbg6lm1693av-onixos-rescue-static-62af7bb2-aarch64/bin/onixos-rescue",
          bind_addr = "192.168.1.52",
          lan_interface = "end0",
          open_firewall = true,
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
          peer_timeout_ms = 1500,
          ucan_enforce = true,
        },
      },
    },

    mantle-daemon = {
      service = "mantle-daemon",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          enable_omnibin = false,
        },
      },
    },

    mantle-ratchet-scheduler = {
      service = "mantle-ratchet-scheduler",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          host_role = "failover",
          schedule_interval = "15min",
          randomized_delay_sec = "120s",
        },
      },
    },

    mantle-ca-plane = {
      service = "mantle-ca-plane",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          host_name = "britton-mac-pro",
          host_role = "failover",
          peer_timeout_ms = 1500,
          aspen_vault_url = "http://127.0.0.1:8443",
          sync_interval = "5min",
          randomized_delay_sec = "60s",
          ca_backed_state_dirs = [
            "/var/lib/mantle-ratchet",
            "/var/lib/mac-pro-bench/results",
          ],
          ca_model_assets = [
            {
              name = "mlx-review-current",
              source_path = "/var/lib/mlx-review/current",
              chunk_bytes = 4194304,
              root_name = "model-assets-root",
            },
            {
              name = "mac-pro-bench-fixtures",
              source_path = "/var/lib/mac-pro-bench/fixtures",
              chunk_bytes = 4194304,
              root_name = "model-assets-root",
            },
          ],
        },
      },
    },

    # 5-node replicated Aspen Vault Authority + 3-of-5 Shamir peer unseal policy
    # (local loopback HTTP + direct-LAN Iroh `/onix/vault/1` on end0:8444).
    # Note: `aspen-direct-stream.ncl` already declares `britton-mac-pro` (`end0`,
    # UDP :47923, 5-host symmetric peer mesh); wire the instance here once
    # `branchfs` and `pi-branchfs-assets` are pinned in `britton-mac-pro-packages.json`.
    aspen-vault = {
      service = "aspen-vault",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          aspen_vault_bin = "/nix/store/959hzd13g2lzlghn2dw9ff3ywhn27bry-aspen-vault-0.1.0-ad3d7e728-aarch64/bin/aspen-vault",
          listen_addr = "127.0.0.1:8443",
          state_dir = "/var/lib/aspen-vault",
          kek_file = "/var/lib/aspen-vault/kek.key",
          # Canonical host Ed25519 identity loaded read-only via systemd LoadCredential=
          # (matches iroh-fleet kiln_endpoint_id; multiplexed by /onix/vault/1 & /onix/secrets/1 ALPNs).
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          self_endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
          iroh_listen = "192.168.1.52:8444",
          lan_interface = "end0",
          replication_enable = true,
          kek_peer_quorum = 3,
          replication_peers = [
            {
              host = "britton-desktop",
              lan_ipv4 = "192.168.1.252",
              endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
              vault_port = 8444,
            },
            {
              host = "aspen1",
              lan_ipv4 = "192.168.1.239",
              endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
              vault_port = 8444,
            },
            {
              host = "aspen3",
              lan_ipv4 = "192.168.1.132",
              endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
              vault_port = 8444,
            },
            {
              host = "aspen2",
              lan_ipv4 = "192.168.1.130",
              endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
              vault_port = 8444,
            },
          ],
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

    molten-fabric = {
      service = "molten-fabric",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          live_bind = "192.168.1.52:9444",
          lan_interface = "end0",
          trusted_source_gate_pubkeys = [
            "0c62654d0395ca3c1a376be9c0f2af182381d4b3c9e95b3eaed4ba5964f70f7e",
          ],
        },
      },
    },

    aspen-compute-agent = {
      service = "aspen-compute-agent",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          role = "aarch64-mlx-inference-builder",
          memory_gib = 192,
          capabilities = ["mlx", "vulkan", "vaapi", "gpu", "unified-memory", "aarch64-linux", "native-builder"],
          accelerators = [
            {
              id = "apple-m2-ultra-gpu",
              kind = "apple-m2-ultra-agx",
              runtime = "mlx-vulkan-vaapi",
              device = "/dev/dri/renderD128",
              vram_gib = 144,
              unified_memory = true,
            },
          ],
          lan_ipv4 = "192.168.1.52",
          lan_interface = "end0",
          self_endpoint_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
          peers = [
            {
              host = "britton-desktop",
              lan_ipv4 = "192.168.1.252",
              endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
              iroh_port = 9432,
            },
            {
              host = "aspen1",
              lan_ipv4 = "192.168.1.239",
              endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
              iroh_port = 9432,
            },
            {
              host = "aspen2",
              lan_ipv4 = "192.168.1.130",
              endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
              iroh_port = 9432,
            },
            {
              host = "aspen3",
              lan_ipv4 = "192.168.1.132",
              endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
              iroh_port = 9432,
            },
          ],
        },
      },
    },

    aspen-vcs = {
      service = "aspen-vcs",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          lan_ipv4 = "192.168.1.52",
          lan_interface = "end0",
          self_endpoint_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
          peers = [
            {
              host = "britton-desktop",
              lan_ipv4 = "192.168.1.252",
              endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
              iroh_port = 9435,
            },
            {
              host = "aspen1",
              lan_ipv4 = "192.168.1.239",
              endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
              iroh_port = 9435,
            },
            {
              host = "aspen2",
              lan_ipv4 = "192.168.1.130",
              endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
              iroh_port = 9435,
            },
            {
              host = "aspen3",
              lan_ipv4 = "192.168.1.132",
              endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
              iroh_port = 9435,
            },
          ],
        },
      },
    },

    tern-remote = {
      service = "tern-remote",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          listen_addr = "0.0.0.0:8376",
        },
      },
    },

    binfmt-origin-bpf = {
      service = "binfmt-origin-bpf",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          bpf_object_path = "/var/lib/mantle-binfmt/mantle_origin.bpf.o",
          bpf_pin_path = "/sys/fs/bpf/mantle_origin",
          loader_bin = "/var/lib/mantle-binfmt/mantle-origin-load",
          handler_name = "mantle_origin",
          entry_name = "mantle-origin",
          require_bpf = false,
        },
      },
    },

    mantle-provenance-lsm = {
      service = "mantle-provenance-lsm",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          bpf_object_path = "/var/lib/mantle-provenance/mantle_provenance_lsm.bpf.o",
          bpf_link_pin_path = "/sys/fs/bpf/mantle_provenance_lsm",
          bpf_mmap_link_pin_path = "/sys/fs/bpf/mantle_provenance_mmap_lsm",
          stats_map_pin_path = "/sys/fs/bpf/mantle_provenance_stats",
          policy_map_pin_path = "/sys/fs/bpf/mantle_provenance_policy",
          digests_map_pin_path = "/sys/fs/bpf/mantle_provenance_digests",
          loader_bin = "/var/lib/mantle-provenance/mantle-provenance-lsm-load",
          mode = "enforce",
          mmap_mode = "enforce",
          hw_mask = "apple_m1n1",
          require_allowlist = true,
          require_lsm = false,
        },
      },
    },

    # Future-of-All-OS 7-Leap upstream OnixResearch/onixos service modules on britton-mac-pro
    onixos-ca-boot = {
      service = "onixos-ca-boot",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          require_verified = false,
        },
      },
    },

    onixos-capability-enforcer = {
      service = "onixos-capability-enforcer",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          require_landlock = true,
          fail_on_violation = false,
          audited_units = [
            "mantle-wasi-runner.service",
            "mantle-hw-attest.service",
            "mantle-dice-worker.service",
            "onixos-ca-boot.service",
            "onixos-capability-enforcer.service",
            "onixos-planetary-node.service",
            "onixos-zero-downtime.service",
            "onixos-self-evolve.service",
            "onixos-adopt-gate.service",
            "onixos-noble-multikernel.service",
            "onixos-aspen-noble-bridge.service",
          ],
        },
      },
    },

    onixos-planetary-node = {
      service = "onixos-planetary-node",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          iroh_endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
          iroh_only = true,
        },
      },
    },

    onixos-zero-downtime = {
      service = "onixos-zero-downtime",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          require_boot_bless = true,
          require_immutable_code_root = true,
        },
      },
    },

    onixos-self-evolve = {
      service = "onixos-self-evolve",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {},
      },
    },

    onixos-adopt-gate = {
      service = "onixos-adopt-gate",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          store_root = "/mantle/store",
          require_mantle = true,
        },
      },
    },

    # Waves 2 & 4 Sovereign Noble Multikernel + Aspen-Noble Bridge upstream ServiceModules on britton-mac-pro
    onixos-noble-multikernel = {
      service = "onixos-noble-multikernel",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          require_verified = false,
        },
      },
    },

    onixos-aspen-noble-bridge = {
      service = "onixos-aspen-noble-bridge",
      roles.default = {
        machines = ["britton-mac-pro"],
        settings = {
          require_live_daemons = false,
        },
      },
    },

    mantle-composefs-store = {
      service = "mantle-composefs-store",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          erofs_image_path = "/var/lib/kiln-mantle/erofs/mantle-store.erofs",
          manifest_receipt_path = "/var/lib/kiln-mantle/erofs/composefs-manifest.json",
          mountpoint = "/mantle/erofs-store",
          overlay_mountpoint = "/mantle/composefs-store",
          cas_objects_dir = "/var/lib/kiln-mantle/cas/objects",
          require_erofs = false,
        },
      },
    },

    mantle-dice-worker = {
      service = "mantle-dice-worker",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          arch = "aarch64-linux",
          accelerators = ["aurora", "ane_t6021"],
          iroh_endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
          iroh_only = true,
          aspen_cas_url = "http://127.0.0.1:7780",
          max_concurrent_actions = 8,
        },
      },
    },

    mantle-wasi-runner = {
      service = "mantle-wasi-runner",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          require_wasmtime = false,
          verify_probe_digest = true,
          allow_network = false,
          inherit_host_env = false,
        },
      },
    },

    mantle-hw-attest = {
      service = "mantle-hw-attest",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          hw_root_kind = 'apple_m1n1,
          credential_dir = "/run/mantle-hw-attest",
          max_ucan_ttl_secs = 300,
          require_ephemeral_ramfs = true,
          require_hw_root = false,
        },
      },
    },

    # Waves 3 & 5 Declarative Noble Runtime Services on britton-mac-pro (aarch64)
    noble-execd = {
      service = "noble-execd",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          mantle_store_dir = "/mantle/store",
          runtime_bin_dir = "/var/lib/noble-runtime/bin",
          proof_path = "/run/noble-execd/proof.json",
          register_binfmt = true,
          require_ready = false,
        },
      },
    },

    noble-ca-fabric = {
      service = "noble-ca-fabric",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          mantle_store_dir = "/mantle/store",
          unified_state_dir = "/var/lib/kiln-mantle/state",
          runtime_bin_dir = "/var/lib/noble-runtime/bin",
          proof_path = "/run/noble-ca-fabric/proof.json",
          require_ready = false,
        },
      },
    },

    noble-iroh-store = {
      service = "noble-iroh-store",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          mantle_store_dir = "/mantle/store",
          unified_state_dir = "/var/lib/kiln-mantle/state",
          runtime_bin_dir = "/var/lib/noble-runtime/bin",
          data_dir = "/var/lib/noble-iroh-store",
          proof_path = "/run/noble-iroh-store/proof.json",
          author_id = "britton-mac-pro",
          peer_exchange = "direct",
          require_ready = false,
        },
      },
    },

    noble-ouroboros = {
      service = "noble-ouroboros",
      roles.host = {
        machines = ["britton-mac-pro"],
        settings = {
          mantle_store_dir = "/mantle/store",
          runtime_bin_dir = "/var/lib/noble-runtime/bin",
          store_dir = "/var/lib/noble-ouroboros/store",
          proof_path = "/run/noble-ouroboros/proof.json",
          require_ready = false,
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
