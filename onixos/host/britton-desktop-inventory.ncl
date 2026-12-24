# OnixOS zero-Nix ext4-root + ZFS-`/nix` (`datapool/nix`) systemd-host
# inventory for `britton-desktop` (AMD Ryzen 9 9950X3D, 60 GiB RAM, dual
# Tenstorrent Blackhole P150x2, headless compute & fleet control-plane server).
#
# Hybrid ext4 root (`/dev/disk/by-partlabel/disk-main-root-samsung-9100`) +
# ZFS `/nix` (`datapool/nix`) initrd configuration plus the full P0/P1
# production control-plane & compute stack:
#   - P0: `kiln-fleet-coordinator` (3-node Molten Raft HA primary leader,
#     `herdr-kiln`, Cairn/GitHub intake, `kiln-worker-daemon`), `kiln-factory`
#     (`kiln-web-service`, Mantle bundle seeder, Cloudflare DNS),
#     `traefik-tailnet-proxy` (`traefik`, `collie-serve`, `radicle-ci-reports`,
#     `ddclient-private`, `static-server-{demo,test}`), `underclass-gateway`
#     (`underclass`, `underclass-mesh-gateway`), `britton-desktop-storage`
#     (`datapool` ZFS import/quotas, ARC/bclone guards, `/tmp` on `datapool/tmp`,
#     `cargo-target-prune`, `agents.slice`/`user-1555.slice`, `chronyd`, WoL,
#     desktop udev rules, fuse3)
#   - P1: `rustfs-celld-kache` (`rustfs`, backup/restore probe, Drift,
#     `kache-rustfs`, `celld`, `celld-site`, `celld-site-ingress`),
#     `tenstorrent-p150x2` (`tt-kmd`, 1GiB hugepages, receipt-bound
#     `qwen38-p150x2`, `tt-model-lease-reconcile`, `tt-vibethinker-benchmark`,
#     `llamacpp-server-supra-router`), `kiln-aspen-ci` (`kiln-aspen-canary-*`,
#     `kiln-aspen-radicle-ci-*`, `radicle-ci-broker`, `radicle-seaglass-replicate`),
#     `cloud-hypervisor-host` (`br-chv` `172.16.0.1/24` + `dnsmasq`), `syncthing`,
#     `aspen-direct-stream` (`:47923` LAN UDP + `pi-branchfs-sync`)
#   - Fleet/Core: `iroh-fleet`, `mantle-fleet`, `p2p-builder-pool-host`,
#     `onixos-builder`, `swarm-worker-toolchain`, `slurm` (controller + worker),
#     `radicle-node`, `borgbackup`, `gdrive-vault`, `prometheus`, `grafana`,
#     `loki`, `homepage-dashboard`, `mesh-llm`, `docker`, `zram`,
#     `thunderbolt-link`, `rex`, `aspen-vault`, `onix-creds-agent`
#
# Strictly zero-Nix (NO `nix`, `nix-store`, `molten-node`, `kache-nix-rust`, or
# `nix-daemon`) and zero Clan vars (`onix-creds-agent` AF_UNIX socket delivery
# backed by Aspen Vault).
#
#   onix build britton-desktop --inventory onixos/host/britton-desktop-inventory.ncl \
#     --lib <onixos>/lib --services <onixos>/modules --services onixos/services --json
fun onix =>
  let core = (import "../../inventory/core/machines.ncl").machines.britton-desktop in
  let dropped_tags = ["boot-partition-gc", "minimal-docs", "remote-builders", "initrd-ssh"] in
  let on_desktop = fun instances =>
    instances
    |> std.record.map (fun _instance definition =>
      std.record.update
        "roles"
        (
          definition.roles
          |> std.record.map (fun _role placement =>
            (std.record.remove "tags" placement) & { machines = ["britton-desktop"] }
          )
        )
        definition
    )
  in
  let only_desktop = fun instances =>
    instances
    |> std.record.map (fun _instance definition =>
      let roles =
        definition.roles
        |> std.record.map (fun _role placement =>
          if !(std.record.has_field "machines" placement) then
            placement
          else if std.typeof placement.machines == 'Record then
            let machines =
              placement.machines
              |> std.record.fields
              |> std.array.filter (fun machine => machine == "britton-desktop")
              |> std.array.map (fun machine => { field = machine, value = placement.machines."%{machine}" })
              |> std.record.from_array
            in
            if machines == {} then
              std.record.remove "machines" placement
            else
              std.record.update "machines" machines placement
          else
            let machines = placement.machines |> std.array.filter (fun machine => machine == "britton-desktop") in
            if machines == [] then
              std.record.remove "machines" placement
            else
              std.record.update "machines" machines placement
        )
        |> std.record.filter (fun _role placement =>
          std.record.has_field "machines" placement || std.record.has_field "tags" placement
        )
      in
      std.record.update "roles" roles definition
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
    groups | force = ["wheel", "docker", "render", "video", "dialout", "kvm"],
    shell = "/run/current-system/sw/bin/fish",
    openssh.authorized_keys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII6Mya4qU+UPAe2FUnR9L+s1Ny8MkZSA14X+aiGRJV/g id_bd",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICmUkgxD4TMuj6NNzwv3Vns70Zj7EmMWVgTYVp89LPDu herdr-mobile",
      "restrict,command=\"/run/current-system/sw/bin/nu --no-config-file /etc/kiln/upload-pack.nu\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKbntFxdADITtJJE+s8s+u8gj+to6eDVee4UK/YtD4FG kiln-fleet@britton-desktop",
    ],
  }
  in
  let borg_base = (import "../instances/borgbackup.ncl").borgbackup in
  let borg_desktop_excludes = [
    "/home/brittonr/models",
    "/home/brittonr/.rustup",
    "/home/brittonr/.elan",
    "/var/lib/radicle-backup",
    "/var/lib/qwen38-p150x2",
  ]
  in
  let desktop_instances = {
    host-base = {
      service = "onixos-host-base",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          hostname = "britton-desktop",
          domain = "clan",
          timezone = "America/New_York",
          # Live britton-desktop dual-NVMe layout (machines/britton-desktop/disko.nix):
          #   NVMe 0: Samsung 9100 PRO 2TB (ESP + swap + ext4 root)
          #   NVMe 1: Samsung 9100 PRO 4TB (ZFS datapool with datapool/nix mounted in initrd)
          root_device = "/dev/disk/by-partlabel/disk-main-root-samsung-9100",
          root_fs_type = "ext4",
          zfs_host_id = "07e6df3e",
          initrd_zfs_pools = ["datapool"],
          initrd_mounts = [
            {
              source = "datapool/nix",
              target = "/nix",
              fs_type = "zfs",
              options = "zfsutil",
            },
          ],
          filesystems = [
            {
              device = "/dev/disk/by-partlabel/disk-main-ESP-samsung-9100",
              mount_point = "/boot",
              fs_type = "vfat",
              options = "umask=0077",
              pass = 2,
            },
            {
              device = "/dev/disk/by-partlabel/disk-main-swap-samsung-9100",
              mount_point = "none",
              fs_type = "swap",
              options = "defaults",
              pass = 0,
            },
            {
              device = "datapool/nix",
              mount_point = "/nix",
              fs_type = "zfs",
              options = "x-initrd.mount,defaults,zfsutil",
            },
            {
              device = "datapool/cargo-target",
              mount_point = "/home/brittonr/.cargo-target",
              fs_type = "zfs",
              options = "defaults,zfsutil",
            },
            {
              device = "datapool/git",
              mount_point = "/home/brittonr/git",
              fs_type = "zfs",
              options = "defaults,nofail,zfsutil",
            },
            {
              device = "datapool/tmp",
              mount_point = "/tmp",
              fs_type = "zfs",
              options = "defaults,noatime,nofail",
            },
            {
              device = "datapool/kache-nix",
              mount_point = "/var/cache/kache-nix",
              fs_type = "zfs",
              options = "defaults,nofail,zfsutil",
            },
            {
              device = "datapool/radicle-seed",
              mount_point = "/var/lib/radicle",
              fs_type = "zfs",
              options = "defaults,nofail,zfsutil",
            },
            {
              device = "datapool/radicle-backup",
              mount_point = "/var/lib/radicle-backup",
              fs_type = "zfs",
              options = "defaults,nofail,zfsutil",
            },
          ],
          boot_loader = {
            kind = 'grub,
            esp = "/boot",
            timeout = 5,
            generations = 5,
            commit = { enable = true, remote_ack = true, timeout = 300, interval = 5 },
          },
          kernel_version = "6.18.60",
          firmware = 'amd,
          console = ["ttyS0,115200", "tty0"],
          kernel_params = [
            "zswap.enabled=1",
            "lsm=landlock,yama,apparmor,bpf",
            "apparmor=1",
            "loglevel=3",
          ],
          initrd_modules = ["nvme", "ahci", "sd_mod", "virtio_pci", "virtio_blk", "ext4", "zfs"],
          kernel_modules = ["atkbd", "br_netfilter", "bridge", "ctr", "kvm-amd", "loop", "lz4", "lz4_compress", "overlay", "tun", "veth", "xt_nat", "zfs"],
          dhcp_match = ["enp13s0"],
          nss_hosts = ["mymachines", "mdns4_minimal", "[NOTFOUND=return]", "resolve", "[!UNAVAIL=return]", "files", "myhostname", "dns"],
          root_authorized_keys = host_root_keys,
        },
      },
    },

    host-common = {
      service = "host-common",
      roles.host.machines = ["britton-desktop"],
    },

    host-extra = {
      service = "host-extra",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          # Stock EEVDF scheduling (machines/britton-desktop/configuration.nix:530).
          scx_scheduler = "",
          static_addresses = [
            {
              interface = "enp13s0",
              addresses = ["192.168.1.252/24"],
              gateway = "192.168.1.1",
            },
          ],
        },
      },
    },

    host-policy = {
      service = "host-policy",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          ram_gb = 60,
        },
      },
    },

    fhs-compat = {
      service = "fhs-compat",
      roles.host.machines = ["britton-desktop"],
    },

    zram = {
      service = "zram",
      roles.host.machines = ["britton-desktop"],
    },

    docker = {
      service = "docker",
      roles.host.machines = ["britton-desktop"],
    },

    thunderbolt-link = {
      service = "thunderbolt-link",
      roles.host.machines = ["britton-desktop"],
    },

    rex = {
      service = "rex",
      roles.host.machines = ["britton-desktop"],
    },

    # Direct-LAN Iroh/Mantle/Kiln/P2P-Builder/Toolchain fleet stack
    iroh-fleet = {
      service = "iroh-fleet",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          lan_interface = "enp13s0",
          open_firewall = true,
        },
      },
    },

    mantle-fleet = {
      service = "mantle-fleet",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          uid = 1555,
          home = "/home/brittonr",
          cas_http_enable = true,
          cas_bind_address = "127.0.0.1",
          cas_iroh_bind_address = "192.168.1.252",
          cas_iroh_interface = "enp13s0",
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
        machines = ["britton-desktop"],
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
        machines = ["britton-desktop"],
        settings = {
          host_role = "failover",
          schedule_interval = "15min",
          randomized_delay_sec = "150s",
        },
      },
    },

    mantle-ca-plane = {
      service = "mantle-ca-plane",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          host_name = "britton-desktop",
          host_role = "failover",
          peer_timeout_ms = 1500,
          aspen_vault_url = "http://127.0.0.1:8443",
          sync_interval = "5min",
          randomized_delay_sec = "75s",
          ca_backed_state_dirs = [
            "/etc/prometheus",
            "/etc/grafana",
            "/var/lib/kiln-fleet",
            "/var/lib/swarm-news-site",
          ],
          ca_model_assets = [
            {
              name = "supra-router",
              source_path = "/var/lib/llamacpp-server-supra-router",
              chunk_bytes = 4194304,
              root_name = "model-assets-root",
            },
          ],
        },
      },
    },

    p2p-builder-pool = {
      service = "p2p-builder-pool-host",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          firewall_interface = "enp13s0",
          lend_cpus = 8,
          lend_memory = "8G",
          lend_jobs = 2,
          builder_id = "britton-desktop",
        },
      },
    },

    onixos-builder = {
      service = "onixos-builder",
      roles.host = {
        machines = ["britton-desktop"],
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
        machines = ["britton-desktop"],
        settings = {
          schedule = "daily",
          disk_guard_interval = "*:0/15",
          keep_generations = 5,
          min_free_gb = 30,
          max_disk_used_pct = 85,
          journal_vacuum_size = "200M",
        },
      },
    },

    onixos-boot-bless = {
      service = "onixos-boot-bless",
      roles.host = {
        machines = ["britton-desktop"],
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

    # Flip enable = true once britton-desktop's catalog lock pins kiln with `iroh-converge daemon`.
    onixos-converged = {
      service = "onixos-converged",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          enable = false,
          mode = "observe_only",
          fleet_manifest_path = "/etc/kiln/iroh-fleet.json",
          iroh_secret_key_path = "/var/lib/kiln-fleet/iroh-secret.key",
          gc_lock_file = "/nix/var/onixos/gc.lock",
          watermark_file = "/var/lib/onixos-converged/watermark.json",
          pending_switch_file = "/var/lib/onixos-converged/pending-switch.json",
          quorum_policy = "peer-health-majority",
          lan_interface = "enp13s0",
          open_firewall = false,
        },
      },
    },

    # Flip enable = true + rescue_source_bin once the static onixos-rescue binary ships in closure.
    onixos-rescue-iroh = {
      service = "onixos-rescue-iroh",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          enable = true,
          rescue_source_bin = "/nix/store/zfj6fnlv8d1d0wcsfj87hwhz399hg17c-onixos-rescue-static-ea4f7410-x86_64/bin/onixos-rescue",
          bind_addr = "192.168.1.252",
          lan_interface = "enp13s0",
          open_firewall = true,
        },
      },
    },

    swarm-worker-toolchain = {
      service = "swarm-worker-toolchain",
      roles.host.machines = ["britton-desktop"],
    },

    molten-fabric = {
      service = "molten-fabric",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          live_bind = "192.168.1.252:9444",
          lan_interface = "enp13s0",
        },
      },
    },

    aspen-compute-agent = {
      service = "aspen-compute-agent",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          role = "control-plane-compute",
          memory_gib = 60,
          capabilities = ["p150", "tt-metalium", "fast-build", "raft-voter", "x86_64-linux"],
          accelerators = [
            {
              id = "tt-p150-0",
              kind = "tenstorrent-blackhole-p150",
              runtime = "tt-metalium",
              device = "/dev/tenstorrent/0",
              vram_gib = 32,
              unified_memory = false,
            },
            {
              id = "tt-p150-1",
              kind = "tenstorrent-blackhole-p150",
              runtime = "tt-metalium",
              device = "/dev/tenstorrent/1",
              vram_gib = 32,
              unified_memory = false,
            },
            {
              id = "amd-igpu-0",
              kind = "amd-igpu",
              runtime = "vulkan",
              device = "/dev/dri/renderD128",
              vram_gib = 2,
              unified_memory = true,
            },
          ],
          lan_ipv4 = "192.168.1.252",
          lan_interface = "enp13s0",
          self_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
          peers = [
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
        machines = ["britton-desktop"],
        settings = {
          lan_ipv4 = "192.168.1.252",
          lan_interface = "enp13s0",
          self_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
          peers = [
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
        machines = ["britton-desktop"],
        settings = {
          listen_addr = "0.0.0.0:8376",
        },
      },
    },

    # Phase 2 P0 britton-desktop control-plane & storage services
    kiln-fleet-coordinator = {
      service = "kiln-fleet-coordinator",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          node_id = "britton-desktop",
          lan_interface = "enp13s0",
          credentials_mode = 'socket,
        },
      },
    },

    kiln-factory = {
      service = "kiln-factory",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          credentials_mode = 'socket,
        },
      },
    },

    traefik-tailnet-proxy = {
      service = "traefik-tailnet-proxy",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          domain = "onix.computer",
          tailnet_hostname = "britton-desktop.bison-tailor.ts.net",
          reports_enable = true,
          static_servers = {
            demo = {
              directory = "/var/www/demo",
              port = 8889,
              host = "0.0.0.0",
              open_firewall = false,
            },
            test = {
              directory = "/var/www/test",
              port = 8888,
              host = "0.0.0.0",
              open_firewall = false,
            },
          },
          credentials_mode = 'socket,
        },
      },
    },

    underclass-gateway = {
      service = "underclass-gateway",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          bind_address = "127.0.0.1:8080",
          open_firewall = false,
          credentials_mode = 'socket,
        },
      },
    },

    britton-desktop-storage = {
      service = "britton-desktop-storage",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          pool_name = "datapool",
          host_id = "07e6df3e",
          # onixos-host-base owns zfs-mount.service and /etc/tmpfiles.d/tmp.conf when ZFS is enabled.
          manage_zfs_mount = false,
          tmpfiles_tmp_config_name = "10-britton-desktop-tmp.conf",
          override_tmp_mount_dropin = true,
          wol_interface = "enp13s0",
          mask_sleep_targets = true,
        },
      },
    },

    # Phase 2 P1 britton-desktop storage/inference/CI/VM services
    rustfs-celld-kache = {
      service = "rustfs-celld-kache",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          bind_address = "100.110.43.11",
          firewall_interface = "tailscale0",
          open_firewall = true,
          rustfs_enable = true,
          backup_enable = true,
          drift_enable = true,
          kache_enable = true,
          celld_enable = true,
          celld_site_enable = true,
          credentials_mode = 'socket,
        },
      },
    },

    tenstorrent-p150x2 = {
      service = "tenstorrent-p150x2",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          operator_user = "brittonr",
          qwen_enable = true,
          qwen_listen_address = "127.0.0.1",
          qwen_port = 8000,
        },
      },
    },

    kiln-aspen-ci = {
      service = "kiln-aspen-ci",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {},
      },
    },

    cloud-hypervisor-host = {
      service = "cloud-hypervisor-host",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          vm_prefix = "172.16.0",
          lan_interface = "enp13s0",
          bridge = "br-chv",
          tap_interface = "tap0",
        },
      },
    },

    syncthing = {
      service = "syncthing",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          user = "brittonr",
          group = "users",
          open_firewall = true,
        },
      },
    },

    aspen-direct-stream = {
      service = "aspen-direct-stream",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {},
      },
    },

    # Slurm controller + worker (matches live britton-desktop slurmctld + slurmd topology)
    slurm = {
      service = "slurm",
      roles.controller = {
        machines = ["britton-desktop"],
        settings = {
          lan_interface = "enp13s0",
          run_slurmd = true,
          munge_key_credential_path = "/run/artifacts/slurm-munge-key/munge.key",
          credentials_mode = 'socket,
        },
      },
    },

    # Radicle secondary seed replica
    radicle-node = {
      service = "radicle-node",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          alias = "britton-desktop-radicle",
          expected_node_fingerprint = "SHA256:JHQTPqoMr4kLqBsrAPSRNXUuzETiHAoiKBM/VWftmEg",
          public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFhdoEMqM5DzDil2+4i6zo2hbSlzrLG7GxSU9hd/bYiZ",
          node_listen_address = "100.110.43.11",
          external_address = "100.110.43.11:8776",
          node_firewall_interface = "tailscale0",
          httpd_enabled = false,
          reconcile_policy = true,
          credentials_mode = 'socket,
        },
      },
    },

    # BorgBackup client (aspen1 target + desktop-only exclusions from backup-scope.nix)
    borgbackup = {
      service = "borgbackup",
      roles.client = {
        machines = ["britton-desktop"],
        settings =
          (std.record.remove "exclude" borg_base.roles.client.settings)
          & {
            exclude = borg_base.roles.client.settings.exclude @ borg_desktop_excludes,
            credentials_mode = 'socket,
          },
      },
    },

    # Encrypted Google Drive FUSE vault + dual-account off-site Restic backups
    gdrive-vault = {
      service = "gdrive-vault",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          s3_enable = false,
          backup_jobs = {
            "gdrive-backup-primary" = {
              remote_name = "google-drive",
              repo_prefix = "Onix-Restic-Fleet",
              rclone_conf_path = "/run/artifacts/gdrive-backup-primary/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-primary/restic-password",
              schedule = "*-*-* 03:45:00",
              paths = [
                "/home/brittonr/Documents",
                "/home/brittonr/Pictures",
                "/home/brittonr/Calibre Library",
                "/datapool/bookshelf",
                "/datapool/rustfs-authority-backup",
                "/var/lib/radicle-backup",
                "/home/brittonr/.omp/agent/sessions",
                "/home/brittonr/.pi/agent/sessions",
              ],
            },
            "gdrive-backup-personal" = {
              remote_name = "google-drive-personal",
              repo_prefix = "Onix-Restic-Personal",
              rclone_conf_path = "/run/artifacts/gdrive-backup-personal/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-personal/restic-password",
              schedule = "*-*-* 05:15:00",
              paths = [
                "/home/brittonr/Documents",
                "/home/brittonr/Pictures",
                "/datapool/bookshelf",
                "/datapool/rustfs-authority-backup",
                "/var/lib/radicle-backup",
              ],
            },
          },
          credentials_mode = 'socket,
        },
      },
    },

    # Private mesh-llm joiner + research forwarder with Underclass loopback route
    mesh-llm-private-inference = {
      service = "mesh-llm",
      roles.default = {
        machines.britton-desktop.settings = {
          mesh_nodes = {
            aspen1 = "seed",
            aspen2 = "joiner",
            aspen3 = "joiner",
            britton-desktop = "joiner",
          },
          mode = "joiner",
          endpoint_url = "http://127.0.0.1:8000/v1",
          extra_endpoints.underclass = "http://127.0.0.1:18081/v1",
          mesh_bind_address = "100.110.43.11",
          backend_unit = "qwen38-p150x2.service",
          research_mode = 'forwarder,
          research_target_peer = "78a2aff7b646eacd8a53f073b04c635a6ca38b9123443e0a73539acda302b08a",
          credentials_mode = 'socket,
        },
      },
    },

    # 5-node replicated Aspen Vault Authority + AF_UNIX credential broker (zero Clan vars,
    # zero Tailscale HTTP SPOF: local loopback primary + 4 direct-LAN Iroh peers).
    aspen-vault = {
      service = "aspen-vault",
      roles.host = {
        machines = ["britton-desktop"],
        settings = {
          aspen_vault_bin = "/nix/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728/bin/aspen-vault",
          listen_addr = "127.0.0.1:8443",
          state_dir = "/var/lib/aspen-vault",
          kek_file = "/var/lib/aspen-vault/kek.key",
          # Canonical host Ed25519 identity loaded read-only via systemd LoadCredential=
          # (matches iroh-fleet kiln_endpoint_id; multiplexed by /onix/vault/1 & /onix/secrets/1 ALPNs).
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          self_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
          iroh_listen = "192.168.1.252:8444",
          lan_interface = "enp13s0",
          replication_enable = true,
          kek_peer_quorum = 3,
          replication_peers = [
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
        machines = ["britton-desktop"],
        settings = {
          machine_name = "britton-desktop",
          # Safe zero-Tailscale cutover order: direct-LAN aspen1 HTTP first until
          # Track 1 catalog replication lands & parity is verified, then local
          # loopback standby, followed by pre-wired direct-LAN Iroh peers.
          vault_endpoints = [
            "http://192.168.1.239:8443",
            "http://127.0.0.1:8443",
            "iroh://1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94@192.168.1.239:8444",
            "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444",
            "iroh://7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa@192.168.1.130:8444",
            "iroh://9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846@192.168.1.52:8444",
          ],
          sealing_key_file = "/var/lib/onix-creds-agent/sealing.key",
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          mappings_map = {
            # Core system credentials
            borgbackup_repokey = {
              unit = "borgbackup-job-aspen1.service",
              credential_name = "borgbackup.repokey",
              scope = "machine:britton-desktop",
              artifact = "borgbackup",
              file = "borgbackup.repokey",
            },
            borgbackup_ssh = {
              unit = "borgbackup-job-aspen1.service",
              credential_name = "borgbackup.ssh",
              scope = "machine:britton-desktop",
              artifact = "borgbackup",
              file = "borgbackup.ssh",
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
              scope = "machine:britton-desktop",
              artifact = "user-password-brittonr",
              file = "user-password-hash",
            },

            # Kiln Fleet Coordinator + Kiln Factory + Traefik + Underclass (P0)
            kiln_fleet_cluster_key = {
              unit = "kiln-fleet.service",
              credential_name = "cluster-key",
              scope = "shared",
              artifact = "kiln-fleet-cluster-key",
              file = "cluster.key",
            },
            kiln_fleet_ssh_key = {
              unit = "kiln-fleet.service",
              credential_name = "kiln-fleet-ssh-key",
              scope = "machine:britton-desktop",
              artifact = "kiln-fleet-ssh",
              file = "id_ed25519",
            },
            kiln_fleet_swarm_secret_key = {
              unit = "kiln-fleet.service",
              credential_name = "swarm-secret-key",
              scope = "machine:britton-desktop",
              artifact = "swarm-news-identity-kiln",
              file = "secret-key",
            },
            kiln_fleet_swarm_password = {
              unit = "kiln-fleet.service",
              credential_name = "swarm-password",
              scope = "machine:britton-desktop",
              artifact = "swarm-news-identity-kiln",
              file = "password",
            },
            kiln_fleet_github_token = {
              unit = "kiln-fleet-github-poll.service",
              credential_name = "github-token",
              scope = "machine:britton-desktop",
              artifact = "kiln-fleet-github-token",
              file = "token",
            },
            kiln_worker_daemon_github_shadow_token = {
              unit = "kiln-worker-daemon.service",
              credential_name = "github-shadow-token",
              scope = "machine:britton-desktop",
              artifact = "kiln-fleet-github-shadow-token",
              file = "token",
            },
            kiln_factory_dns_cloudflare_token = {
              unit = "kiln-factory-dns.service",
              credential_name = "cloudflare_token",
              scope = "shared",
              artifact = "cloudflare-dns",
              file = "api_token",
            },
            traefik_env = {
              unit = "traefik.service",
              credential_name = "traefik-env",
              scope = "machine:britton-desktop",
              artifact = "tailscale-traefik",
              file = "traefik-env",
            },
            ddclient_private_cloudflare_token = {
              unit = "ddclient-private.service",
              credential_name = "cloudflare_token",
              scope = "shared",
              artifact = "cloudflare-dns",
              file = "api_token",
            },
            underclass_env = {
              unit = "underclass.service",
              credential_name = "underclass-env",
              scope = "machine:britton-desktop",
              artifact = "underclass",
              file = "env-file",
            },
            underclass_mesh_gateway_proxy_key = {
              unit = "underclass-mesh-gateway.service",
              credential_name = "proxy-key",
              scope = "machine:britton-desktop",
              artifact = "underclass",
              file = "proxy-key",
            },

            # RustFS + Drift + Kache-RustFS + Celld + Celld-Site (P1)
            rustfs_env = {
              unit = "rustfs.service",
              credential_name = "rustfs-env",
              scope = "shared",
              artifact = "rustfs-rustfs-cluster",
              file = "env-file",
            },
            rustfs_backup_env = {
              unit = "rustfs-authority-backup.service",
              credential_name = "rustfs-env",
              scope = "shared",
              artifact = "rustfs-rustfs-cluster",
              file = "env-file",
            },
            rustfs_restore_probe_env = {
              unit = "rustfs-authority-restore-probe.service",
              credential_name = "rustfs-env",
              scope = "shared",
              artifact = "rustfs-rustfs-cluster",
              file = "env-file",
            },
            drift_provision_rustfs_env = {
              unit = "drift-rustfs-provision.service",
              credential_name = "rustfs-env",
              scope = "shared",
              artifact = "rustfs-rustfs-cluster",
              file = "env-file",
            },
            drift_provision_drift_env = {
              unit = "drift-rustfs-provision.service",
              credential_name = "drift-env",
              scope = "shared",
              artifact = "drift-rustfs-brittonr",
              file = "env-file",
            },
            kache_provision_rustfs_env = {
              unit = "kache-rustfs-storage-provision.service",
              credential_name = "rustfs-env",
              scope = "shared",
              artifact = "rustfs-rustfs-cluster",
              file = "env-file",
            },
            kache_provision_kache_env = {
              unit = "kache-rustfs-storage-provision.service",
              credential_name = "kache-env",
              scope = "shared",
              artifact = "kache-rustfs-kache-remote",
              file = "aws-env",
            },
            kache_rustfs_env = {
              unit = "kache-rustfs.service",
              credential_name = "kache-env",
              scope = "shared",
              artifact = "kache-rustfs-kache-remote",
              file = "aws-env",
            },
            celld_provision_rustfs_env = {
              unit = "celld-storage-provision.service",
              credential_name = "rustfs-env",
              scope = "shared",
              artifact = "rustfs-rustfs-cluster",
              file = "env-file",
            },
            celld_provision_celld_env = {
              unit = "celld-storage-provision.service",
              credential_name = "celld-env",
              scope = "shared",
              artifact = "celld-celld-lab",
              file = "aws-env",
            },
            celld_env = {
              unit = "celld.service",
              credential_name = "celld-env",
              scope = "shared",
              artifact = "celld-celld-lab",
              file = "aws-env",
            },
            celld_site_provision_rustfs_env = {
              unit = "celld-site-storage-provision.service",
              credential_name = "rustfs-env",
              scope = "shared",
              artifact = "rustfs-rustfs-cluster",
              file = "env-file",
            },
            celld_site_provision_celld_site_env = {
              unit = "celld-site-storage-provision.service",
              credential_name = "celld-site-env",
              scope = "shared",
              artifact = "celld-site-celld",
              file = "aws-env",
            },
            celld_site_env = {
              unit = "celld-site.service",
              credential_name = "celld-site-env",
              scope = "shared",
              artifact = "celld-site-celld",
              file = "aws-env",
            },

            # GDrive Vault + Off-site Restic backups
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

            # Slurm + Radicle + Grafana + Mesh-LLM
            slurm_munge_key = {
              unit = "munged.service",
              credential_name = "munge.key",
              scope = "shared",
              artifact = "slurm-munge-key",
              file = "munge.key",
            },
            radicle_node_public_key = {
              unit = "radicle-node.service",
              credential_name = "dev.radicle.node.public",
              scope = "machine:britton-desktop",
              artifact = "radicle-seed-replica-radicle-forge-secondary-seed",
              file = "node-public-key",
            },
            radicle_node_secret_key = {
              unit = "radicle-node.service",
              credential_name = "dev.radicle.node.secret",
              scope = "machine:britton-desktop",
              artifact = "radicle-seed-replica-radicle-forge-secondary-seed",
              file = "node-private-key",
            },
            grafana_admin_password = {
              unit = "grafana.service",
              credential_name = "admin_password",
              scope = "machine:britton-desktop",
              artifact = "grafana",
              file = "admin_password",
            },
            grafana_secret_key = {
              unit = "grafana.service",
              credential_name = "secret_key",
              scope = "machine:britton-desktop",
              artifact = "grafana",
              file = "secret_key",
            },
            mesh_llm_invite_aspen1 = {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen1",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen1",
            },
            mesh_llm_invite_aspen2 = {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen2",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen2",
            },
            mesh_llm_invite_aspen3 = {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen3",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen3",
            },
            mesh_llm_invite_britton_desktop = {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-britton-desktop",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "britton-desktop",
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
        britton-desktop = {
          name = "britton-desktop",
          system = core.system,
          class = 'onixos,
          tags = core.tags |> std.array.filter (fun tag => !(std.array.elem tag dropped_tags)),
          addresses.lan = "192.168.1.252",
          deploy.targetHost = core.deploy.targetHost,
          age_public_key = (std.array.first (import "../../sops/machines/britton-desktop/key.json")).publickey,
          onixos = {
            runtime = 'systemd_host,
            host = {
              package_index = "britton-desktop-packages.json",
              secrets_dir = "../../vars",
            },
          },
        },
      },

    instances
      | { _ : onix.Instance }
      =
        on_desktop (
          (import "../instances/users.ncl")
          & (import "../instances/sshd.ncl")
          & (import "../instances/tailscale.ncl")
        )
        & only_desktop (
          (import "../instances/prometheus.ncl")
          & (import "../instances/grafana.ncl")
          & (import "../instances/loki.ncl")
          & (import "../instances/homepage-dashboard.ncl")
        )
        & {
          user-brittonr.roles.default.settings = brittonr & { credentials_mode = 'socket },
          br-tailnet.roles.peer.settings = {
            enable_ssh | force = false,
            credentials_mode = 'socket,
          },
          grafana.roles.server.settings.credentials_mode = 'socket,
        }
        & desktop_instances,
  }
