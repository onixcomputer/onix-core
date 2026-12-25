# OnixOS systemd-host inventory for aspen1: proves self-hosting OnixOS
# generation builds (e.g. built directly on native OnixOS aspen2 with zero
# nix-daemon) carrying the full Wave 10 zero-Tailscale direct-LAN fleet stack:
#   - iroh-fleet (5-host Ed25519 + 11 canonical ALPNs on enp191s0)
#   - kiln-fleet-cluster (3-node Molten Raft standby voter on 192.168.1.239:9420/:9421)
#   - kiln-fleet-agent (herdr-kiln + status-reporter + disk-gc)
#   - mantle-fleet (Ed25519-pinned Iroh QUIC CAS on 192.168.1.239:7781)
#   - molten-node (bounded host Molten daemon with BLAKE3 source-gate trust)
#   - aspen-vault (5-node replicated Aspen Vault Authority on 127.0.0.1:8443 + direct-LAN Iroh /onix/vault/1, zero Clan vars)
#   - onix-creds-agent (AF_UNIX credential broker backed by Aspen Vault with local sealing key, zero Clan vars)
#
#   onix build aspen1 --inventory onixos/host/aspen1-inventory.ncl \
#     --lib <onixos>/lib --services <onixos>/modules --services onixos/services --json
fun onix =>
  let core = (import "../../inventory/core/machines.ncl").machines.aspen1 in
  let self_healing = import "../lib/self-healing-boot.ncl" in
  let dropped_tags = ["boot-partition-gc", "minimal-docs", "remote-builders", "initrd-ssh"] in
  let on_aspen1 = fun instances =>
    instances
    |> std.record.map (fun _instance definition =>
      std.record.update
        "roles"
        (
          definition.roles
          |> std.record.map (fun _role placement =>
            (std.record.remove "tags" placement) & { machines = ["aspen1"] }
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
    openssh.authorized_keys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
      "restrict,command=\"/run/current-system/sw/bin/nu --no-config-file /etc/kiln/upload-pack.nu\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKbntFxdADITtJJE+s8s+u8gj+to6eDVee4UK/YtD4FG kiln-fleet@britton-desktop",
    ],
  }
  in
  let aspen1_instances = {
    host-base = {
      service = "onixos-host-base",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          hostname = "aspen1",
          domain = "clan",
          timezone = "America/New_York",
          # machines/aspen1/disko.nix live GPT PARTLABELs on nvme0n1.
          root_device = "/dev/disk/by-partlabel/2b9da525b4caa0fb65abfd9526c297436f95",
          root_fs_type = "ext4",
          filesystems = [
            {
              device = "/dev/disk/by-partlabel/48006d3282d40fec2123cc439c3248e94f9b",
              mount_point = "/boot",
              fs_type = "vfat",
              options = "umask=0077",
            },
          ],
          boot_loader = {
            kind = 'grub,
            esp = "/boot",
            timeout = 5,
            generations = 2,
            commit = { enable = true, remote_ack = true, timeout = 300, interval = 5 },
          },
          kernel_version = "7.3.0",
          firmware = 'amd,
          console = ["ttyS0,115200", "tty0"],
          kernel_params
            | self_healing.KernelPanicAutoRebootParams
            = [
              "zswap.enabled=1",
              "amdgpu.gttsize=102400",
              "ttm.pages_limit=26214400",
              "amd_pstate=active",
              "lsm=landlock,yama,apparmor,bpf",
              "apparmor=1",
              "loglevel=4",
              "panic=10",
            ],
          initrd_modules = ["nvme", "ahci", "sd_mod", "virtio_pci", "virtio_blk", "ext4", "realtek"],
          kernel_modules = ["amdgpu", "atkbd", "br_netfilter", "bridge", "ctr", "kvm-amd", "loop", "lz4", "lz4_compress", "overlay", "tun", "veth", "xt_nat"],
          dhcp_match = ["enp191s0"],
          nss_hosts = ["mymachines", "mdns4_minimal", "[NOTFOUND=return]", "resolve", "[!UNAVAIL=return]", "files", "myhostname", "dns"],
          root_authorized_keys = host_root_keys,
        },
      },
    },

    host-common = {
      service = "host-common",
      roles.host.machines = ["aspen1"],
    },

    host-extra = {
      service = "host-extra",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          scx_scheduler = "scx_bpfland",
          # Idempotently guarantee 192.168.1.239/24 on enp191s0 via `ip address replace`
          # (systemd-networkd's DUID can receive a different DHCP lease than NixOS dhcpcd).
          static_addresses = [
            {
              interface = "enp191s0",
              addresses = ["192.168.1.239/24"],
              gateway = "192.168.1.1",
            },
          ],
        },
      },
    },

    docker = {
      service = "docker",
      roles.host.machines = ["aspen1"],
    },

    zram = {
      service = "zram",
      roles.host.machines = ["aspen1"],
    },

    thunderbolt-link = {
      service = "thunderbolt-link",
      roles.host.machines = ["aspen1"],
    },

    amd-gpu-runtime = {
      service = "amd-gpu-runtime",
      roles.host.machines = ["aspen1"],
    },

    host-policy = {
      service = "host-policy",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          ram_gb = 128,
          ttm_pages_limit = 26214400,
        },
      },
    },

    host-tools = {
      service = "host-tools",
      roles.host.machines = ["aspen1"],
    },

    initrd-ssh = {
      service = "initrd-ssh",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          port = 2222,
          interface = "enp191s0",
          driver_module = "r8169",
          authorized_keys = host_root_keys,
        },
      },
    },

    fhs-compat = {
      service = "fhs-compat",
      roles.host.machines = ["aspen1"],
    },

    rex = {
      service = "rex",
      roles.host.machines = ["aspen1"],
    },

    iroh-fleet = {
      service = "iroh-fleet",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          lan_interface = "enp191s0",
          open_firewall = true,
        },
      },
    },

    kiln-fleet-cluster = {
      service = "kiln-fleet-cluster",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          node_id = "aspen1",
          preferred_leader = "britton-desktop",
          bootstrap = false,
          lan_interface = "enp191s0",
          # Firewall UDP 9420/9421 is opened by iroh-fleet on enp191s0.
          open_firewall = false,
          credentials_mode = 'socket,
        },
      },
    },

    kiln-fleet-agent = {
      service = "kiln-fleet-agent",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          uid = 1555,
          home = "/home/brittonr",
          herdr_session = "kiln",
          coordinator_url = "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9421",
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          # kiln-fleet-cluster owns /var/lib/kiln-fleet as 0711 kiln-fleet:kiln-fleet.
          manage_state_dir = false,
          worktree_root = "/home/brittonr/.local/state/kiln-fleet/worktrees",
          required_units = [
            "herdr-kiln.service",
            "kiln-fleet.service",
            "mantle-rust-cache.service",
            "mantle-cas-http.service",
            # molten-node.service requires upstream Nix-daemon-free source verification
            # (molten-node-source-binding-v2 hardcodes `nix --store daemon`); kiln-fleet.service
            # runs the embedded 3-node Molten Raft quorum natively.
          ],
        },
      },
    },

    mantle-fleet = {
      service = "mantle-fleet",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          uid = 1555,
          home = "/home/brittonr",
          cas_http_enable = true,
          cas_bind_address = "127.0.0.1",
          cas_iroh_bind_address = "192.168.1.239",
          cas_iroh_interface = "enp191s0",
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
        machines = ["aspen1"],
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
        machines = ["aspen1"],
        settings = {
          host_role = "failover",
          schedule_interval = "15min",
          randomized_delay_sec = "90s",
        },
      },
    },

    mantle-ca-plane = {
      service = "mantle-ca-plane",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          host_name = "aspen1",
          host_role = "failover",
          peer_timeout_ms = 1500,
          aspen_vault_url = "http://192.168.1.239:8443",
          sync_interval = "5min",
          randomized_delay_sec = "45s",
        },
      },
    },

    molten-node = {
      service = "molten-node",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          node_id = "node:aspen1",
          state_dir = "/var/lib/molten",
          unclean_restart = 'classify,
          source_trust_public_key = "molten-source-signer-1:elsd9Ov4F0QziSXJt/I4k9r8p2IcfZddTS1Nmll8Sws=",
          source_trust_selection = {
            binding_ref = "blake3:007703c2007e3706de26d2f77ef5721ac3db1f3e6bd39f364badf363ff3ae9fa",
            policy_ref = "blake3:e045c1f58ded52d1d1454096b8fc7618cebab06fd4b7b250c1be93a88bce394c",
            profile_ref = "blake3:72bfa625443fa916e93cd47bb0d011e937adf0d5ff87a8e06ac2505bfd8ef87f",
          },
        },
      },
    },

    molten-fabric = {
      service = "molten-fabric",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          # Dedicated user/group so molten-fabric merges cleanly alongside legacy molten-node (`user = "molten"`).
          user = "molten-fabric",
          group = "molten-fabric",
          live_bind = "192.168.1.239:9444",
          lan_interface = "enp191s0",
        },
      },
    },

    aspen-compute-agent = {
      service = "aspen-compute-agent",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          role = "rdma-inference-voter",
          memory_gib = 128,
          capabilities = ["rocm", "vulkan", "gpu", "unified-memory", "thunderbolt-rdma", "raft-voter", "x86_64-linux"],
          accelerators = [
            {
              id = "amd-strix-halo-0",
              kind = "amd-radeon-8060s",
              runtime = "rocm-vulkan",
              device = "/dev/dri/renderD128",
              vram_gib = 100,
              unified_memory = true,
            },
          ],
          lan_ipv4 = "192.168.1.239",
          lan_interface = "enp191s0",
          self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
          peers = [
            {
              host = "britton-desktop",
              lan_ipv4 = "192.168.1.252",
              endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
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
            {
              host = "britton-mac-pro",
              lan_ipv4 = "192.168.1.52",
              endpoint_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
              iroh_port = 9432,
            },
          ],
        },
      },
    },

    aspen-vcs = {
      service = "aspen-vcs",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          lan_ipv4 = "192.168.1.239",
          lan_interface = "enp191s0",
          self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
          peers = [
            {
              host = "britton-desktop",
              lan_ipv4 = "192.168.1.252",
              endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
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
            {
              host = "britton-mac-pro",
              lan_ipv4 = "192.168.1.52",
              endpoint_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
              iroh_port = 9435,
            },
          ],
        },
      },
    },

    tern-remote = {
      service = "tern-remote",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          listen_addr = "0.0.0.0:8376",
        },
      },
    },

    onixos-builder = {
      service = "onixos-builder",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          workspace_dir = "/var/lib/onixos-builder",
        },
      },
    },

    onixos-gc = {
      service = "onixos-gc",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          schedule = "daily",
          disk_guard_interval = "*:0/15",
          keep_generations = 3,
          min_free_gb = 30,
          max_disk_used_pct = 85,
          journal_vacuum_size = "200M",
        },
      },
    },

    onixos-boot-bless = {
      service = "onixos-boot-bless",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          runtime_watchdog_sec = "60s",
          reboot_watchdog_sec = "2min",
          kexec_watchdog_sec = "2min",
          required_units = ["sshd.service"],
          min_free_mb = 1024,
          critical_used_pct = 95,
          auto_rollback_on_failure = true,
          max_rollback_attempts = 1,
        },
      },
    },

    # Flip enable = true once aspen1's catalog lock pins kiln with `iroh-converge daemon`.
    onixos-converged = {
      service = "onixos-converged",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          enable = false,
          mode = "observe_only",
          fleet_manifest_path = "/etc/kiln/iroh-fleet.json",
          iroh_secret_key_path = "/var/lib/kiln-fleet/iroh-secret.key",
          gc_lock_file = "/nix/var/onixos/gc.lock",
          watermark_file = "/var/lib/onixos-converged/watermark.json",
          pending_switch_file = "/var/lib/onixos-converged/pending-switch.json",
          quorum_policy = "peer-health-majority",
          lan_interface = "enp191s0",
          open_firewall = false,
        },
      },
    },

    # Flip enable = true + rescue_source_bin once the static onixos-rescue binary ships in closure.
    onixos-rescue-iroh = {
      service = "onixos-rescue-iroh",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          enable = true,
          rescue_source_bin = "/nix/store/zfj6fnlv8d1d0wcsfj87hwhz399hg17c-onixos-rescue-static-ea4f7410-x86_64/bin/onixos-rescue",
          bind_addr = "192.168.1.239",
          lan_interface = "enp191s0",
          open_firewall = true,
        },
      },
    },

    p2p-builder-pool = {
      service = "p2p-builder-pool-host",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          lend_cpus = 4,
          lend_memory = "8G",
          lend_jobs = 2,
          builder_id = "aspen1",
        },
      },
    },

    swarm-worker-toolchain = {
      service = "swarm-worker-toolchain",
      roles.host.machines = ["aspen1"],
    },

    # Full aspen1 production stateful & compute services (Wave 13 OnixOS port;
    # Wave 28 + Wave 29 full AF_UNIX socket migration — zero service secrets in Clan vars/).
    swarm-news = {
      service = "swarm-news",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          # Preserve live NixOS DynamicUser state at /var/lib/private/renews-swarm
          # (17 MB news.db) so trial boot & rollback share the exact same database.
          dynamic_user = true,
          state_dir = "/var/lib/renews-swarm",
          dns_enable = true,
          backup_enable = true,
          backup_dir = "/var/backups/renews-swarm",
          ha_replication = true,
          gossip_bootstrap_peers = {
            aspen2 = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
            aspen3 = "0ce1b3d2b06fc83fc41107d536bf810a323f1aa6d829910a6ef0f86fc36d4e7b",
            britton-desktop = "b4350ab53a20549ef67c715eb1ba1d92723ee43dea17d39e64b86737bfa4ee25",
          },
          credentials_mode = 'socket,
        },
      },
    },

    renews-iroh = {
      service = "renews-iroh",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
          ha_replication = true,
          gossip_bootstrap_peers = {
            aspen2 = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
            aspen3 = "0ce1b3d2b06fc83fc41107d536bf810a323f1aa6d829910a6ef0f86fc36d4e7b",
            britton-desktop = "b4350ab53a20549ef67c715eb1ba1d92723ee43dea17d39e64b86737bfa4ee25",
          },
          credentials_mode = 'socket,
        },
      },
    },

    cloudflare-tunnel = {
      service = "cloudflare-tunnel",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          tunnel_name = "aspen1-services",
          ingress = {
            "vault.robitzs.ch" = "http://127.0.0.1:8222",
            "auth.robitzs.ch" = "http://127.0.0.1:9081",
            "buildbot.blr.dev" = "http://127.0.0.1:8010",
            "matrix.onix.computer" = "http://127.0.0.1:8008",
            "onix.computer" = "http://127.0.0.1:8008",
            "git.onix.computer" = "http://127.0.0.1:8080",
          },
          credentials_mode = 'socket,
        },
      },
    },

    vaultwarden = {
      service = "vaultwarden",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          admin_token_file = "/run/artifacts/vaultwarden-brittonr-vault/admin_token",
          credentials_mode = 'socket,
        },
      },
    },

    borgbackup-server = {
      service = "borgbackup",
      roles.server = {
        machines = ["aspen1"],
        settings = {
          address = "192.168.1.239",
          directory = "/var/lib/borg",
          clients = {
            aspen2 = {
              allow_sub_repos = false,
              authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKYxgDhVl6nDRVCEYawGG09Ta+lZV1dD+M9YyRA7fm0R"],
            },
            aspen3 = {
              allow_sub_repos = false,
              authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP3uynAWeqo/0Bjz2C9DLbdj6US89Ns4+RxrMTOsMHda"],
            },
            bonsai = {
              allow_sub_repos = false,
              authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB+Vp/fbtKSiN72AmUcreki5aX61fCzjkGmK2oMuOFRw"],
            },
            britton-desktop = {
              allow_sub_repos = false,
              authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHQ4ejjMgvhoTMUgmbiKgnD7aPpEMLuzsWpJba24jz1S"],
            },
            britton-fw = {
              allow_sub_repos = false,
              authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIZHLbIUa8VpuKVvXwJunQmcVL991LcXqVCcY79dx/xF"],
            },
          },
        },
      },
    },

    gdrive-vault = {
      service = "gdrive-vault",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          s3_enable = true,
          s3_listen_address = "100.100.103.95",
          s3_port = 39100,
          s3_access_key_id = "onix-gdrive-vault",
          backup_jobs = {
            "gdrive-backup-primary" = {
              remote_name = "google-drive",
              repo_prefix = "Onix-Restic-Fleet",
              rclone_conf_path = "/run/artifacts/gdrive-backup-primary/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-primary/restic-password",
              schedule = "*-*-* 03:15:00",
              paths = [
                "/var/lib/vaultwarden",
                "/var/backups/renews-swarm",
                "/var/backup/niks3",
                "/var/lib/calibre-server",
                "/var/lib/audiobookshelf-main",
                "/var/lib/radicle",
              ],
            },
            "gdrive-backup-personal" = {
              remote_name = "google-drive-personal",
              repo_prefix = "Onix-Restic-Personal",
              rclone_conf_path = "/run/artifacts/gdrive-backup-personal/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-personal/restic-password",
              schedule = "*-*-* 04:45:00",
              paths = [
                "/var/lib/vaultwarden",
                "/var/backups/renews-swarm",
                "/var/backup/niks3",
                "/var/lib/calibre-server",
                "/var/lib/audiobookshelf-main",
              ],
            },
          },
          credentials_mode = 'socket,
        },
      },
    },

    postgresql = {
      service = "postgresql",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          data_dir = "/var/lib/postgresql/17",
          extra_authentication = "local all niks3 peer",
          settings = {
            jit = "off",
            max_wal_senders = 3,
            wal_level = "replica",
          },
          ensure_users = [
            { name = "matrix-synapse" },
            { name = "niks3" },
            { name = "buildbot" },
          ],
          ensure_databases = [
            {
              name = "matrix-synapse",
              owner = "matrix-synapse",
              encoding = "UTF8",
              lc_collate = "C",
              lc_ctype = "C",
              template = "template0",
            },
            {
              name = "niks3",
              owner = "niks3",
            },
            {
              name = "buildbot",
              owner = "buildbot",
            },
          ],
        },
      },
    },

    matrix-synapse = {
      service = "matrix-synapse",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          credentials_mode = 'socket,
        },
      },
    },

    radicle-node = {
      service = "radicle-node",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBQ+KJ+eom0pj3nC4ZfHgz2366xYlprolTuOc22xVoSj radicle@aspen1",
          httpd_enabled = true,
          reconcile_policy = true,
          credentials_mode = 'socket,
        },
      },
    },

    slurm = {
      service = "slurm",
      roles.worker = {
        machines = ["aspen1"],
        settings = {
          munge_key_credential_path = "/run/artifacts/slurm-munge-key/munge.key",
          credentials_mode = 'socket,
        },
      },
    },

    searxng = {
      service = "searxng",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          base_url = "https://aspen1.bison-tailor.ts.net/",
          instance_name = "Onix Search",
          enable_kagi = true,
          kagi_default = true,
          kagi_tailscale_logins = ["brittonrobitzsch@gmail.com"],
          kagi_env_file = "/run/artifacts/searxng-searxng-aspen1-kagi/env-file",
          enable_tidal = true,
          tidal_env_file = "/run/artifacts/searxng-searxng-aspen1-tidal/env-file",
          credentials_mode = 'socket,
        },
      },
    },

    diffusion-gemma = {
      service = "diffusion-gemma",
      roles.host = {
        machines = ["aspen1"],
      },
    },

    harmonia = {
      service = "harmonia",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          bind = "192.168.1.239:5000",
          lan_interface = "enp191s0",
          credentials_mode = 'socket,
        },
      },
    },

    # 5-node replicated Aspen Vault Authority + AF_UNIX credential broker (zero Clan vars/,
    # zero Tailscale HTTP SPOF: direct-LAN RFC1918 HTTP on enp191s0:8443 firewalled strictly
    # to the 5 fleet hosts' exact /32 IPv4s + live direct-LAN Iroh `/onix/vault/1` on enp191s0:8444).
    aspen-vault = {
      service = "aspen-vault",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          # Standalone minimal-TCB 5-node HA replicated + peer-Shamir aspen-vault (wave72 ad3d7e728).
          aspen_vault_bin = "/nix/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728/bin/aspen-vault",
          listen_addr = "192.168.1.239:8443",
          state_dir = "/var/lib/aspen-vault",
          # Use JSON-serializable `kek_file` at the inventory boundary so
          # `onix build` (`inventory_json_view` / `nickel export`) succeeds;
          # `aspen-vault.ncl` lifts this into the `'LocalFile` CredentialSource ADT.
          kek_file = "/var/lib/aspen-vault/kek.key",
          # Canonical host Ed25519 identity loaded read-only via systemd LoadCredential=
          # (matches iroh-fleet kiln_endpoint_id; multiplexed by /onix/vault/1 & /onix/secrets/1 ALPNs).
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
          iroh_listen = "192.168.1.239:8444",
          lan_interface = "enp191s0",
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
            {
              host = "britton-mac-pro",
              lan_ipv4 = "192.168.1.52",
              endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
              vault_port = 8444,
            },
          ],
        },
      },
    },

    onix-creds-agent = {
      service = "onix-creds-agent",
      roles.host = {
        machines = ["aspen1"],
        settings = {
          machine_name = "aspen1",
          vault_endpoints = [
            "http://192.168.1.239:8443",
            "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444",
            "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444",
            "iroh://7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa@192.168.1.130:8444",
            "iroh://9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846@192.168.1.52:8444",
          ],
          sealing_key_file = "/var/lib/onix-creds-agent/sealing.key",
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          mappings_map = {
            cloudflare_tunnel_credentials = {
              unit = "cloudflared-tunnel-aspen1-services.service",
              credential_name = "credentials.json",
              scope = "machine:aspen1",
              artifact = "cloudflare-tunnel-aspen1-services",
              file = "credentials.json",
            },
            gdrive_backup_personal_rclone_conf = {
              unit = "gdrive-backup-personal.service",
              credential_name = "rclone-conf",
              scope = "shared",
              artifact = "gdrive-backup-personal",
              file = "rclone-conf",
            },
            gdrive_backup_personal_restic_password = {
              unit = "gdrive-backup-personal.service",
              credential_name = "restic-password",
              scope = "shared",
              artifact = "gdrive-backup-personal",
              file = "restic-password",
            },
            gdrive_backup_primary_rclone_conf = {
              unit = "gdrive-backup-primary.service",
              credential_name = "rclone-conf",
              scope = "shared",
              artifact = "gdrive-backup-primary",
              file = "rclone-conf",
            },
            gdrive_backup_primary_restic_password = {
              unit = "gdrive-backup-primary.service",
              credential_name = "restic-password",
              scope = "shared",
              artifact = "gdrive-backup-primary",
              file = "restic-password",
            },
            gdrive_vault_mount_crypt_password = {
              unit = "gdrive-vault-mount.service",
              credential_name = "crypt-password",
              scope = "shared",
              artifact = "gdrive-vault",
              file = "crypt-password",
            },
            gdrive_vault_mount_crypt_salt = {
              unit = "gdrive-vault-mount.service",
              credential_name = "crypt-salt",
              scope = "shared",
              artifact = "gdrive-vault",
              file = "crypt-salt",
            },
            gdrive_vault_mount_personal_rclone_conf = {
              unit = "gdrive-vault-mount.service",
              credential_name = "personal-rclone-conf",
              scope = "shared",
              artifact = "gdrive-backup-personal",
              file = "rclone-conf",
            },
            gdrive_vault_mount_primary_rclone_conf = {
              unit = "gdrive-vault-mount.service",
              credential_name = "primary-rclone-conf",
              scope = "shared",
              artifact = "gdrive-backup-primary",
              file = "rclone-conf",
            },
            gdrive_vault_s3_crypt_password = {
              unit = "gdrive-vault-s3.service",
              credential_name = "crypt-password",
              scope = "shared",
              artifact = "gdrive-vault",
              file = "crypt-password",
            },
            gdrive_vault_s3_crypt_salt = {
              unit = "gdrive-vault-s3.service",
              credential_name = "crypt-salt",
              scope = "shared",
              artifact = "gdrive-vault",
              file = "crypt-salt",
            },
            gdrive_vault_s3_personal_rclone_conf = {
              unit = "gdrive-vault-s3.service",
              credential_name = "personal-rclone-conf",
              scope = "shared",
              artifact = "gdrive-backup-personal",
              file = "rclone-conf",
            },
            gdrive_vault_s3_primary_rclone_conf = {
              unit = "gdrive-vault-s3.service",
              credential_name = "primary-rclone-conf",
              scope = "shared",
              artifact = "gdrive-backup-primary",
              file = "rclone-conf",
            },
            gdrive_vault_s3_secret_key = {
              unit = "gdrive-vault-s3.service",
              credential_name = "s3-secret-key",
              scope = "shared",
              artifact = "gdrive-vault",
              file = "s3-secret-key",
            },
            harmonia_signing_key = {
              unit = "harmonia.service",
              credential_name = "sign-key-0",
              scope = "machine:aspen1",
              artifact = "nix-signing-key",
              file = "key",
            },
            kiln_fleet_cluster_key = {
              unit = "kiln-fleet.service",
              credential_name = "cluster-key",
              scope = "shared",
              artifact = "kiln-fleet-cluster-key",
              file = "cluster.key",
            },
            matrix_synapse_registration_shared_secret = {
              unit = "matrix-synapse.service",
              credential_name = "registration-shared-secret",
              scope = "machine:aspen1",
              artifact = "matrix-synapse",
              file = "synapse-registration_shared_secret",
            },
            radicle_node_public_key = {
              unit = "radicle-node.service",
              credential_name = "dev.radicle.node.public",
              scope = "machine:aspen1",
              artifact = "radicle-node-radicle-forge-bootstrap",
              file = "node-public-key",
            },
            radicle_node_secret_key = {
              unit = "radicle-node.service",
              credential_name = "dev.radicle.node.secret",
              scope = "machine:aspen1",
              artifact = "radicle-node-radicle-forge-bootstrap",
              file = "node-private-key",
            },
            renews_iroh_bot_ada_grok = {
              unit = "renews-iroh.service",
              credential_name = "bot-ada-grok",
              scope = "machine:aspen1",
              artifact = "renews-bot-passwords",
              file = "ada-grok",
            },
            renews_iroh_bot_britton_grok = {
              unit = "renews-iroh.service",
              credential_name = "bot-britton-grok",
              scope = "machine:aspen1",
              artifact = "renews-bot-passwords",
              file = "britton-grok",
            },
            searxng_kagi_env = {
              unit = "searxng.service",
              credential_name = "kagi-env",
              scope = "machine:aspen1",
              artifact = "searxng-searxng-aspen1-kagi",
              file = "env-file",
            },
            searxng_searx_env = {
              unit = "searxng.service",
              credential_name = "searx-env",
              scope = "machine:aspen1",
              artifact = "searxng-searxng-aspen1",
              file = "env-file",
            },
            searxng_tidal_env = {
              unit = "searxng.service",
              credential_name = "tidal-env",
              scope = "machine:aspen1",
              artifact = "searxng-searxng-aspen1-tidal",
              file = "env-file",
            },
            slurm_munge_key = {
              unit = "munged.service",
              credential_name = "munge.key",
              scope = "shared",
              artifact = "slurm-munge-key",
              file = "munge.key",
            },
            swarm_news_bot_aspen1 = {
              unit = "swarm-news.service",
              credential_name = "bot-aspen1",
              scope = "shared",
              artifact = "swarm-news-password-aspen1",
              file = "password",
            },
            swarm_news_bot_aspen3 = {
              unit = "swarm-news.service",
              credential_name = "bot-aspen3",
              scope = "shared",
              artifact = "swarm-news-password-aspen3",
              file = "password",
            },
            swarm_news_bot_britton_desktop = {
              unit = "swarm-news.service",
              credential_name = "bot-britton-desktop",
              scope = "shared",
              artifact = "swarm-news-password-britton-desktop",
              file = "password",
            },
            swarm_news_bot_kiln = {
              unit = "swarm-news.service",
              credential_name = "bot-kiln",
              scope = "shared",
              artifact = "swarm-news-password-kiln",
              file = "password",
            },
            swarm_news_dns_api_token = {
              unit = "swarm-news-dns.service",
              credential_name = "api_token",
              scope = "shared",
              artifact = "cloudflare-cloudflare-brittonr",
              file = "api_token",
            },
            swarm_news_iroh_key = {
              unit = "swarm-news.service",
              credential_name = "iroh-key",
              scope = "machine:aspen1",
              artifact = "swarm-news-server",
              file = "secret-key",
            },
            tailscale_auth_key = {
              unit = "tailscaled-autoconnect.service",
              credential_name = "tailscale-auth-key",
              scope = "shared",
              artifact = "tailscale-br-tailnet",
              file = "auth_key",
            },
            user_password_brittonr = {
              unit = "user-password-brittonr.service",
              credential_name = "user-password-hash",
              scope = "machine:aspen1",
              artifact = "user-password-brittonr",
              file = "user-password-hash",
            },
            vaultwarden_admin_token = {
              unit = "vaultwarden.service",
              credential_name = "admin_token",
              scope = "machine:aspen1",
              artifact = "vaultwarden-brittonr-vault",
              file = "admin_token",
            },
          },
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
        aspen1 = {
          name = "aspen1",
          system = core.system,
          class = 'onixos,
          tags = core.tags |> std.array.filter (fun tag => !(std.array.elem tag dropped_tags)),
          addresses.lan = "192.168.1.239",
          deploy.targetHost = core.deploy.targetHost,
          age_public_key = (std.array.first (import "../../sops/machines/aspen1/key.json")).publickey,
          onixos = {
            runtime = 'systemd_host,
            host = {
              package_index = "aspen1-packages.json",
              # Single-source Clan vars/ readiness (Wave 17): all aspen1/shared
              # artifacts are verified present in ../../vars with valid SOPS age
              # envelopes for aspen1. Keep "../secrets" until flake.lock bumps
              # onix-modules/onix CLI to >= 530a7a95 (which adds Auto/clan_vars
              # resolution), then flip to secrets_dir = "../../vars" (and
              # optional secrets_layout = 'clan_vars) and prune onixos/secrets/.
              secrets_dir = "../secrets",
            },
          },
        },
      },

    instances
      | { _ : onix.Instance }
      =
        on_aspen1 (
          (import "../instances/users.ncl")
          & (import "../instances/sshd.ncl")
          & (import "../instances/tailscale.ncl")
        )
        & {
          user-brittonr.roles.default.settings = brittonr & { credentials_mode = 'socket },
          br-tailnet.roles.peer.settings.credentials_mode = 'socket,
        }
        & aspen1_instances,
  }
