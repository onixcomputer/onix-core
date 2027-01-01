# OnixOS zero-Nix ZFS-root systemd-host inventory for `aspen3` (ASUS ROG Flow Z13
# GZ302EAC, AMD Strix Halo Ryzen AI MAX+ 395, 128 GiB unified RAM).
#
# Full ZFS root (`zroot/root`) + `/nix`-on-ZFS (`zroot/nix`) initrd configuration
# plus the complete Wayland desktop (`greetd-niri`), PipeWire/WirePlumber/RTKit
# audio (`audio-pipewire`), iwd/BlueZ wireless (`wireless-iwd-bluetooth`),
# Kanata keyboard remapper (`kanata`), Syncthing (`syncthing`), Cloud Hypervisor
# host networking/DHCP (`cloud-hypervisor-host`), Strix Halo hardware/NPU/USB4/
# tablet-mode/herdr-iroh/iroh-ssh (`aspen3-hardware`), and direct-LAN Iroh/Kiln/
# Mantle/Molten/Slurm/Radicle/GDrive-Vault fleet stack, with ZERO `nix`/`nix-store`
# binaries and ZERO Clan vars (`onix-creds-agent` AF_UNIX socket delivery backed
# by Aspen Vault).
#
#   onix build aspen3 --inventory onixos/host/aspen3-inventory.ncl \
#     --lib <onixos>/lib --services <onixos>/modules --services onixos/services --json
fun onix =>
  let core = (import "../../inventory/core/machines.ncl").machines.aspen3 in
  let compute_budget_lib = import "../lib/compute-budget.ncl" in
  let aspen3_scheduler_fifo = compute_budget_lib.default_jobserver_fifo in
  let aspen3_chunk_affinity = true in
  let aspen3_jobserver_group = compute_budget_lib.default_jobserver_group in
  let dropped_tags = ["boot-partition-gc", "minimal-docs", "remote-builders", "initrd-ssh"] in
  let on_aspen3 = fun instances =>
    instances
    |> std.record.map (fun _instance definition =>
      std.record.update
        "roles"
        (
          definition.roles
          |> std.record.map (fun _role placement =>
            (std.record.remove "tags" placement) & { machines = ["aspen3"] }
          )
        )
        definition
    )
  in
  let only_aspen3 = fun instances =>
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
              |> std.array.filter (fun machine => machine == "aspen3")
              |> std.array.map (fun machine => { field = machine, value = placement.machines."%{machine}" })
              |> std.record.from_array
            in
            if machines == {} then
              std.record.remove "machines" placement
            else
              std.record.update "machines" machines placement
          else
            let machines = placement.machines |> std.array.filter (fun machine => machine == "aspen3") in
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
    groups | force = ["wheel", "docker", "render", "video", "input", "seat", "audio", "dialout", "c0sd", "kvm"],
    shell = "/run/current-system/sw/bin/fish",
    openssh.authorized_keys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICmUkgxD4TMuj6NNzwv3Vns70Zj7EmMWVgTYVp89LPDu herdr-mobile",
      "restrict,command=\"/run/current-system/sw/bin/nu --no-config-file /etc/kiln/upload-pack.nu\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKbntFxdADITtJJE+s8s+u8gj+to6eDVee4UK/YtD4FG kiln-fleet@britton-desktop",
    ],
  }
  in
  let aspen3_instances = {
    host-base = {
      service = "onixos-host-base",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          hostname = "aspen3",
          domain = "clan",
          timezone = "America/New_York",
          # Live aspen3 ZFS root + /nix-on-ZFS layout (machines/aspen3/disko.nix & storage.nix).
          root_device = "zroot/root",
          root_fs_type = "zfs",
          zfs_host_id = "81f6943b",
          initrd_zfs_pools = ["zroot"],
          initrd_mounts = [
            {
              source = "zroot/nix",
              target = "/nix",
              fs_type = "zfs",
              options = "defaults",
            },
          ],
          filesystems = [
            {
              device = "/dev/disk/by-partlabel/disk-main-aspen3-ESP",
              mount_point = "/boot",
              fs_type = "vfat",
              options = "umask=0077",
              pass = 2,
            },
            {
              device = "zroot/nix",
              mount_point = "/nix",
              fs_type = "zfs",
              options = "x-initrd.mount,defaults",
            },
            {
              device = "zroot/home",
              mount_point = "/home",
              fs_type = "zfs",
              options = "defaults",
            },
            {
              device = "zroot/cache",
              mount_point = "/home/brittonr/.cache",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/cargo-target",
              mount_point = "/home/brittonr/.cargo-target",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/agents/claude",
              mount_point = "/home/brittonr/.claude",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/agents/config",
              mount_point = "/home/brittonr/.config",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/agents/gemini",
              mount_point = "/home/brittonr/.gemini",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/agents/omp",
              mount_point = "/home/brittonr/.omp",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/agents/state",
              mount_point = "/home/brittonr/.local/state",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/worktrees",
              mount_point = "/home/brittonr/.local/state/worktrees",
              fs_type = "zfs",
              options = "defaults,nofail,x-systemd.requires-mounts-for=/home/brittonr/.local/state",
            },
            {
              device = "zroot/kache-nix",
              mount_point = "/var/cache/kache-nix",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
            {
              device = "zroot/radicle-seed",
              mount_point = "/var/lib/radicle",
              fs_type = "zfs",
              options = "defaults,nofail,zfsutil",
            },
            {
              device = "zroot/var-tmp",
              mount_point = "/var/tmp",
              fs_type = "zfs",
              options = "defaults,nofail",
            },
          ],
          boot_loader = {
            kind = 'grub,
            esp = "/boot",
            timeout = 5,
            generations = 2,
            commit = { enable = true, remote_ack = true, timeout = 300, interval = 5 },
          },
          kernel_version = "6.18.60",
          firmware = 'amd,
          console = ["tty0"],
          kernel_params = [
            "zswap.enabled=1",
            "amd_pstate=active",
            "pci=realloc=on,hpmmioprefsize=1G",
            "mem_sleep_default=s2idle",
            "nohibernate",
            "lsm=landlock,yama,apparmor,bpf",
            "apparmor=1",
            "loglevel=3",
          ],
          initrd_modules = ["nvme", "ahci", "sd_mod", "virtio_pci", "virtio_blk", "ext4", "zfs"],
          kernel_modules = ["amdgpu", "amdxdna", "atkbd", "br_netfilter", "bridge", "ctr", "erofs", "kvm-amd", "loop", "lz4", "lz4_compress", "overlay", "tun", "veth", "xt_nat", "zfs"],
          dhcp_match = ["eth*", "en*"],
          nss_hosts = ["mymachines", "mdns4_minimal", "[NOTFOUND=return]", "resolve", "[!UNAVAIL=return]", "files", "myhostname", "dns"],
          root_authorized_keys = host_root_keys,
        },
      },
    },

    host-common = {
      service = "host-common",
      roles.host.machines = ["aspen3"],
    },

    host-extra = {
      service = "host-extra",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          # Stock EEVDF scheduling on 6.18.60 (machines/aspen3/configuration.nix).
          scx_scheduler = "",
          # Idempotently guarantee 192.168.1.132/24 on eth0 via `ip address replace`
          # (systemd-networkd's DUID can receive a different DHCP lease than NixOS dhcpcd).
          static_addresses = [
            {
              interface = "eth0",
              addresses = ["192.168.1.132/24"],
              gateway = "192.168.1.1",
            },
          ],
        },
      },
    },

    host-policy = {
      service = "host-policy",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          ram_gb = 128,
          ttm_pages_limit = 26214400,
        },
      },
    },

    fhs-compat = {
      service = "fhs-compat",
      roles.host.machines = ["aspen3"],
    },

    amd-gpu-runtime = {
      service = "amd-gpu-runtime",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          gtt_size_mib = 102400,
          ttm_pages_limit = 26214400,
        },
      },
    },

    amd-gpu-exporter = {
      service = "amd-gpu-exporter",
      roles.host.machines = ["aspen3"],
    },

    greetd-niri = {
      service = "greetd-niri",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          greeter_user = "greeter",
          session_user = "brittonr",
          vt = 1,
          show_time = true,
          remember_session = true,
          xkb_layout = "us",
          xkb_options = "caps:escape",
          portal_default = "*",
          # host-extra.ncl owns polkit.service.
          manage_polkit_unit = false,
          # hm-aspen3 (home-manager-profiles) owns /etc/profiles/per-user/brittonr.
          link_home_manager_profile = false,
          after_units = ["user-password-brittonr.service"],
        },
      },
    },

    hm-aspen3 = {
      service = "home-manager-profiles",
      roles.default = {
        machines = ["aspen3"],
        settings = {
          username = "brittonr",
          profiles = ["base", "dev", "noctalia", "social", "creative", "herdr", "kache"],
          extra_system_packages = ["gawk"],
        },
      },
    },

    # Shadow-safe native OnixOS desktop SSOT publisher alongside `hm-aspen3`:
    # materializes `/etc/onix/{cockpit-manifest,niri-keybinds,design-tokens}.json`
    # and `/etc/onix-desktop/home-manifest.json` while keeping user units disabled
    # so Home Manager's user units do not collide before cutover to `mantle-home`.
    onix-desktop = {
      service = "onix-desktop",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          session_user = "brittonr",
          host_profile = "aspen3",
          default_pack = "op-1-field",
          enable_noctalia_sync = false,
          enable_theme_seed = false,
        },
      },
    },

    mantle-home-aspen3 = {
      service = "mantle-home",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          username = "brittonr",
          manifest_path = "/etc/onix-desktop/home-manifest.json",
          adopt_existing = true,
          skip_hooks = true,
          skip_credentials = true,
          after_units = [
            "home-manager-profile-brittonr.service",
            "home-manager-brittonr.service",
          ],
          enable_doctor_timer = true,
          enable_session_service = true,
          session_skip_credentials = true,
        },
      },
    },

    mantle-devshell = {
      service = "mantle-devshell",
      roles.default = {
        machines = ["aspen3"],
        settings = {
          enable_direnv_stdlib = true,
          enable_compat_shims = false,
          enable_rust_cache_wrapper = true,
        },
      },
    },

    audio-pipewire = {
      service = "audio-pipewire",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          bluetooth_codecs = ["ldac", "lc3", "aac", "sbc_xq", "sbc"],
          ldac_quality = "hq",
          mute_on_suspend = true,
          mute_user = "brittonr",
          mute_user_uid = 1555,
        },
      },
    },

    wireless-iwd-bluetooth = {
      service = "wireless-iwd-bluetooth",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          enable_network_configuration = true,
          roam_threshold = -75,
          roam_threshold_5g = -80,
          roam_retry_interval = 20,
          bluetooth_power_on_boot = true,
          bluetooth_experimental = true,
          bluetooth_kernel_experimental = ["6fbaf188-05e0-496a-9885-d6ddfdb4e03e"],
          # host-common.ncl owns avahi-daemon.service; emit conflict-free resolved drop-in.
          mdns_mode = "resolved",
        },
      },
    },

    aspen3-hardware = {
      service = "aspen3-hardware",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          user = "brittonr",
          user_uid = 1555,
          amdxdna_memlock_mib = 256,
          usb_nvme_enable = true,
          usb_nvme_mount_point = "/mnt/usb4-nvme",
          usb_nvme_device = "/dev/disk/by-uuid/a47086f0-54df-4a9e-afec-94d06ad7e41b",
          usb_nvme_fs_type = "ext4",
          usb_nvme_automount = true,
          herdr_iroh_enable = true,
          iroh_ssh_enable = true,
          iroh_ssh_port = 22,
        },
      },
    },

    kanata = {
      service = "kanata",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          keyboard_name = "default",
          dev_names_include = ["AT Translated Set 2 keyboard"],
        },
      },
    },

    cloud-hypervisor-host = {
      service = "cloud-hypervisor-host",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          bridge = "br-chv",
          tap_user = "brittonr",
          legacy_tap = "tap0",
          vm_prefix = "172.16.2",
          lan_interface = "eth0",
        },
      },
    },

    syncthing = {
      service = "syncthing",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          mode = "system",
          user = "brittonr",
          group = "users",
          data_dir = "/home/brittonr",
          config_dir = "/home/brittonr/.config/syncthing",
          gui_address = "127.0.0.1:8384",
          listen_port = 22000,
          discovery_port = 21027,
          open_firewall = true,
        },
      },
    },

    docker = {
      service = "docker",
      roles.host.machines = ["aspen3"],
    },

    zram = {
      service = "zram",
      roles.host.machines = ["aspen3"],
    },

    rex = {
      service = "rex",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          legacy_tailscale_serve = true,
          port_mesh_serve = true,
          port_mesh_local_port = 18080,
          port_mesh_base_url = "https://aspen3-1.bison-tailor.ts.net:7444",
        },
      },
    },

    iroh-fleet = {
      service = "iroh-fleet",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          lan_interface = "eth0",
          open_firewall = true,
        },
      },
    },

    kiln-fleet-cluster = {
      service = "kiln-fleet-cluster",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          node_id = "aspen3",
          preferred_leader = "britton-desktop",
          bootstrap = false,
          lan_interface = "eth0",
          # Firewall UDP 9420/9421 is opened by iroh-fleet on eth0.
          open_firewall = false,
          credentials_mode = 'socket,
        },
      },
    },

    kiln-fleet-agent = {
      service = "kiln-fleet-agent",
      roles.host = {
        machines = ["aspen3"],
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
          ],
        },
      },
    },

    mantle-fleet = {
      service = "mantle-fleet",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          uid = 1555,
          home = "/home/brittonr",
          cas_http_enable = true,
          cas_bind_address = "127.0.0.1",
          cas_iroh_bind_address = "192.168.1.132",
          cas_iroh_interface = "eth0",
          cas_port = 7780,
          cas_iroh_port = 7781,
          peer_timeout_ms = 1500,
          ucan_enforce = true,
          # Relocated /mantle/store/mvj6y8k3xs35cj7kq937xi44q4hl3r93-bubblewrap-0.12.0/bin/bwrap BLAKE3
          sandbox_program_blake3 = "9e5bdea4637dcf7ab22f84f1be33311bf9f609f2cd0c1dd6ab29c6887a5906cd",
        },
      },
    },

    mantle-daemon = {
      service = "mantle-daemon",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          max_concurrency = 8,
          jobserver_fifo_path = aspen3_scheduler_fifo,
          chunk_affinity_enabled = aspen3_chunk_affinity,
          enable_omnibin = false,
        },
      },
    },

    mantle-ratchet-scheduler = {
      service = "mantle-ratchet-scheduler",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          host_role = "failover",
          schedule_interval = "15min",
          randomized_delay_sec = "180s",
        },
      },
    },

    mantle-ca-plane = {
      service = "mantle-ca-plane",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          host_name = "aspen3",
          host_role = "failover",
          peer_timeout_ms = 1500,
          sync_interval = "5min",
          randomized_delay_sec = "90s",
          lazy_store_enable = true,
          unify_blobs_enable = true,
        },
      },
    },

    mantle-composefs-store = {
      service = "mantle-composefs-store",
      roles.host = {
        machines = ["aspen3"],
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

    # Note: `molten-node.ncl` currently pulls `"nix"` (pending upstream
    # Nix-daemon-free `molten-node-source-binding-v2`). Omit `molten-node` here
    # so `aspen3-packages.json` stays strictly zero-Nix; `molten-fabric` pins
    # zero-Nix `molten` + `noble-fleet-tcb` and `kiln-fleet-cluster` runs the
    # embedded 3-node Molten Raft quorum natively.
    molten-fabric = {
      service = "molten-fabric",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          live_bind = "192.168.1.132:9444",
          lan_interface = "eth0",
        },
      },
    },

    aspen-compute-agent = {
      service = "aspen-compute-agent",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          role = "workstation-burst-compute",
          memory_gib = 128,
          max_vcpus = 8,
          jobserver_fifo_path = aspen3_scheduler_fifo,
          chunk_affinity_enabled = aspen3_chunk_affinity,
          global_scheduler_max_jobs = 8,
          manage_jobserver_dir = false,
          jobserver_group = aspen3_jobserver_group,
          join_jobserver_group = true,
          supplementary_groups = ["video", "render", aspen3_jobserver_group],
          capabilities = ["rocm", "vulkan", "cuda", "gpu", "unified-memory", "workstation", "x86_64-linux"],
          accelerators = [
            {
              id = "amd-strix-halo-0",
              kind = "amd-radeon-8060s",
              runtime = "rocm-vulkan",
              device = "/dev/dri/renderD128",
              vram_gib = 100,
              unified_memory = true,
            },
            {
              id = "nvidia-egpu-0",
              kind = "nvidia-rtx-5080-usb4-egpu",
              runtime = "cuda-vulkan",
              device = "/dev/dri/renderD129",
              vram_gib = 16,
              unified_memory = false,
            },
          ],
          lan_ipv4 = "192.168.1.132",
          lan_interface = "eth0",
          self_endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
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
        machines = ["aspen3"],
        settings = {
          lan_ipv4 = "192.168.1.132",
          lan_interface = "eth0",
          self_endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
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
        machines = ["aspen3"],
        settings = {
          listen_addr = "0.0.0.0:8376",
        },
      },
    },

    onixos-builder = {
      service = "onixos-builder",
      roles.host = {
        machines = ["aspen3"],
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
        machines = ["aspen3"],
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
        machines = ["aspen3"],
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

    # Flip enable = true once aspen3's catalog lock pins kiln with `iroh-converge daemon`.
    onixos-converged = {
      service = "onixos-converged",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          enable = false,
          mode = "observe_only",
          fleet_manifest_path = "/etc/kiln/iroh-fleet.json",
          iroh_secret_key_path = "/var/lib/kiln-fleet/iroh-secret.key",
          gc_lock_file = "/nix/var/onixos/gc.lock",
          watermark_file = "/var/lib/onixos-converged/watermark.json",
          pending_switch_file = "/var/lib/onixos-converged/pending-switch.json",
          quorum_policy = "peer-health-majority",
          lan_interface = "eth0",
          open_firewall = false,
        },
      },
    },

    # Flip enable = true + rescue_source_bin once the static onixos-rescue binary ships in closure.
    onixos-rescue-iroh = {
      service = "onixos-rescue-iroh",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          enable = true,
          rescue_source_bin = "/mantle/store/zfj6fnlv8d1d0wcsfj87hwhz399hg17c-onixos-rescue-static-ea4f7410-x86_64/bin/onixos-rescue",
          bind_addr = "192.168.1.132",
          lan_interface = "eth0",
          open_firewall = true,
        },
      },
    },

    p2p-builder-pool = {
      service = "p2p-builder-pool-host",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          firewall_interface = "eth0",
          lend_cpus = 4,
          lend_memory = "8G",
          lend_jobs = 2,
          builder_id = "aspen3",
          jobserver_fifo_path = aspen3_scheduler_fifo,
          chunk_affinity_enabled = aspen3_chunk_affinity,
          global_scheduler_max_jobs = 8,
          manage_jobserver_dir = true,
          jobserver_group = aspen3_jobserver_group,
        },
      },
    },

    swarm-worker-toolchain = {
      service = "swarm-worker-toolchain",
      roles.host.machines = ["aspen3"],
    },

    # Google's Antigravity CLI (agy), which the llm-agents Clan instance
    # installs on aspen3. r[impl onix.onixos.aspen3.antigravity_cli]
    antigravity-cli = {
      service = "antigravity-cli",
      roles.host.machines = ["aspen3"],
    },

    # Complete zero-Nix coding-agent & Antigravity desktop suite (antigravity-hub,
    # claude-code, codex, hermes-agent, opencode, secondary wrappers, Rex hooks).
    llm-agents = {
      service = "llm-agents",
      roles.host.machines = ["aspen3"],
    },

    slurm = {
      service = "slurm",
      roles.worker = {
        machines = ["aspen3"],
        settings = {
          munge_key_credential_path = "/run/artifacts/slurm-munge-key/munge.key",
          credentials_mode = 'socket,
        },
      },
    },

    radicle-node = {
      service = "radicle-node",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          alias = "aspen3-radicle",
          expected_node_fingerprint = "SHA256:TEuGqHuV/3kGZzGiqUGCkCYG8ITfhV3TvJUjddv8fb0",
          public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIINB4gDYkyCk6Hg2xoU/pVsk8rXH+oMCqdrm2nngZTJm",
          node_listen_address = "100.108.13.4",
          external_address = "100.108.13.4:8776",
          node_firewall_interface = "tailscale0",
          httpd_enabled = false,
          reconcile_policy = true,
          credentials_mode = 'socket,
        },
      },
    },

    gdrive-vault = {
      service = "gdrive-vault",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          s3_enable = false,
          backup_jobs = {
            "gdrive-backup-primary" = {
              remote_name = "google-drive",
              repo_prefix = "Onix-Restic-Fleet",
              rclone_conf_path = "/run/artifacts/gdrive-backup-primary/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-primary/restic-password",
              schedule = "*-*-* 04:15:00",
              paths = [
                "/home/brittonr/Documents",
                "/home/brittonr/Pictures",
                "/home/brittonr/.omp/agent/sessions",
                "/home/brittonr/.pi/agent/sessions",
              ],
            },
            "gdrive-backup-personal" = {
              remote_name = "google-drive-personal",
              repo_prefix = "Onix-Restic-Personal",
              rclone_conf_path = "/run/artifacts/gdrive-backup-personal/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-personal/restic-password",
              schedule = "*-*-* 05:45:00",
              paths = [
                "/home/brittonr/Documents",
                "/home/brittonr/Pictures",
              ],
            },
          },
          credentials_mode = 'socket,
        },
      },
    },

    # 5-node replicated Aspen Vault Authority + AF_UNIX credential broker (zero Clan vars/,
    # zero Tailscale HTTP SPOF: local loopback primary + 4 direct-LAN Iroh `/onix/vault/1` peers).
    aspen-vault = {
      service = "aspen-vault",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          aspen_vault_bin = "/mantle/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728/bin/aspen-vault",
          listen_addr = "127.0.0.1:8443",
          state_dir = "/var/lib/aspen-vault",
          kek_file = "/var/lib/aspen-vault/kek.key",
          # Canonical host Ed25519 identity loaded read-only via systemd LoadCredential=
          # (matches iroh-fleet kiln_endpoint_id; multiplexed by /onix/vault/1 & /onix/secrets/1 ALPNs).
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          self_endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
          iroh_listen = "192.168.1.132:8444",
          lan_interface = "eth0",
          replication_enable = true,
          kek_peer_quorum = 3,
          extra_peers = {
            "ebc50af23c83565e7bd1ef28ebf7bcd8804de8f1c0fee26370a2cb4fd82535a7" = "brittonr-aspen3",
          },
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

    roaming-lan-bind = {
      service = "roaming-lan-bind",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          lan_ipv4 = "192.168.1.132",
        },
      },
    },

    onix-creds-agent = {
      service = "onix-creds-agent",
      roles.host = {
        machines = ["aspen3"],
        settings = {
          machine_name = "aspen3",
          # Safe zero-Tailscale cutover order: direct-LAN aspen1 HTTP first until
          # Track 1 catalog replication lands & parity is verified, then local
          # loopback standby, followed by pre-wired direct-LAN Iroh peers.
          vault_endpoints = [
            "http://192.168.1.239:8443",
            "http://127.0.0.1:8443",
            "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444",
            "iroh://1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94@192.168.1.239:8444",
            "iroh://7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa@192.168.1.130:8444",
            "iroh://9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846@192.168.1.52:8444",
          ],
          sealing_key_file = "/var/lib/onix-creds-agent/sealing.key",
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          mappings_map = {
            borgbackup_repokey = {
              unit = "borgbackup-job-aspen1.service",
              credential_name = "borgbackup.repokey",
              scope = "machine:aspen3",
              artifact = "borgbackup",
              file = "borgbackup.repokey",
            },
            borgbackup_ssh = {
              unit = "borgbackup-job-aspen1.service",
              credential_name = "borgbackup.ssh",
              scope = "machine:aspen3",
              artifact = "borgbackup",
              file = "borgbackup.ssh",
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
            kiln_fleet_cluster_key = {
              unit = "kiln-fleet.service",
              credential_name = "cluster-key",
              scope = "shared",
              artifact = "kiln-fleet-cluster-key",
              file = "cluster.key",
            },
            radicle_node_public_key = {
              unit = "radicle-node.service",
              credential_name = "dev.radicle.node.public",
              scope = "machine:aspen3",
              artifact = "radicle-seed-replica-radicle-forge-aspen3-seed",
              file = "node-public-key",
            },
            radicle_node_secret_key = {
              unit = "radicle-node.service",
              credential_name = "dev.radicle.node.secret",
              scope = "machine:aspen3",
              artifact = "radicle-seed-replica-radicle-forge-aspen3-seed",
              file = "node-private-key",
            },
            slurm_munge_key = {
              unit = "munged.service",
              credential_name = "munge.key",
              scope = "shared",
              artifact = "slurm-munge-key",
              file = "munge.key",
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
              scope = "machine:aspen3",
              artifact = "user-password-brittonr",
              file = "user-password-hash",
            },
          },
        },
      },
    },
  }
  in
  # Shift-left host compute-budget contract derived directly from aspen3's
  # configured service planes (`mantle-daemon`, `p2p-builder-pool-host`,
  # `aspen-compute-agent`, `slurm`) and physical capacity (32 vCPUs, 128 GiB).
  # Bumping any plane past aspen3's envelope fails immediately at `nickel eval`.
  let compute_budget | compute_budget_lib.HostComputeBudget = {
    host_vcpus = 32,
    host_memory_gib = aspen3_instances.host-policy.roles.host.settings.ram_gb,
    mantle_max_jobs = aspen3_instances.mantle-daemon.roles.host.settings.max_concurrency,
    p2p_builder_max_jobs = aspen3_instances.p2p-builder-pool.roles.host.settings.lend_cpus,
    compute_agent_max_vcpus = aspen3_instances.aspen-compute-agent.roles.host.settings.max_vcpus,
    slurm_reserved_vcpus = 8,
    mantle_memory_gib = 24,
    p2p_builder_memory_gib =
      compute_budget_lib.parse_memory_limit_gib aspen3_instances.p2p-builder-pool.roles.host.settings.lend_memory,
    compute_agent_memory_gib = 48,
    slurm_reserved_memory_gib = 32,
    chunk_affinity_enabled = aspen3_instances.p2p-builder-pool.roles.host.settings.chunk_affinity_enabled,
    jobserver_fifo_path = aspen3_instances.p2p-builder-pool.roles.host.settings.jobserver_fifo_path,
    jobserver_group = aspen3_instances.p2p-builder-pool.roles.host.settings.jobserver_group,
    allow_oversubscribe = false,
  }
  in
  let _budget_invariants_ok =
    if aspen3_instances.p2p-builder-pool.roles.host.settings.global_scheduler_max_jobs != compute_budget.mantle_max_jobs then
      std.fail_with "aspen3-inventory: p2p-builder-pool global_scheduler_max_jobs must match mantle-daemon max_concurrency"
    else if aspen3_instances.aspen-compute-agent.roles.host.settings.global_scheduler_max_jobs != compute_budget.mantle_max_jobs then
      std.fail_with "aspen3-inventory: aspen-compute-agent global_scheduler_max_jobs must match mantle-daemon max_concurrency"
    else if aspen3_instances.aspen-compute-agent.roles.host.settings.jobserver_fifo_path != compute_budget.jobserver_fifo_path then
      std.fail_with "aspen3-inventory: aspen-compute-agent jobserver_fifo_path must match host compute_budget"
    else if aspen3_instances.mantle-daemon.roles.host.settings.jobserver_fifo_path != compute_budget.jobserver_fifo_path then
      std.fail_with "aspen3-inventory: mantle-daemon jobserver_fifo_path must match host compute_budget"
    else if aspen3_instances.mantle-daemon.roles.host.settings.chunk_affinity_enabled != compute_budget.chunk_affinity_enabled then
      std.fail_with "aspen3-inventory: mantle-daemon chunk_affinity_enabled must match host compute_budget"
    else if aspen3_instances.aspen-compute-agent.roles.host.settings.manage_jobserver_dir && aspen3_instances.p2p-builder-pool.roles.host.settings.manage_jobserver_dir then
      std.fail_with "aspen3-inventory: duplicate jobserver tmpfiles owner (at most one unit may set manage_jobserver_dir = true)"
    else if !(std.array.elem compute_budget.jobserver_group aspen3_instances.aspen-compute-agent.roles.host.settings.supplementary_groups) then
      std.fail_with "aspen3-inventory: aspen-compute-agent supplementary_groups must include compute_budget.jobserver_group for shared FIFO rw access"
    else
      true
  in
  std.deep_seq compute_budget (
    std.seq _budget_invariants_ok {
      machines
        | { _ : onix.Machine }
        | onix.NameMatchesKey
        = {
          aspen3 = {
            name = "aspen3",
            system = core.system,
            class = 'onixos,
            tags = core.tags |> std.array.filter (fun tag => !(std.array.elem tag dropped_tags)),
            addresses.lan = "192.168.1.132",
            deploy.targetHost = core.deploy.targetHost,
            age_public_key = (std.array.first (import "../../sops/machines/aspen3/key.json")).publickey,
            onixos = {
              runtime = 'systemd_host,
              host = {
                package_index = "aspen3-packages.json",
                secrets_dir = "../../vars",
              },
            },
          },
        },

      instances
        | { _ : onix.Instance }
        =
          on_aspen3 (
            (import "../instances/users.ncl")
            & (import "../instances/sshd.ncl")
            & (import "../instances/tailscale.ncl")
          )
          & only_aspen3 (
            (import "../instances/borgbackup.ncl")
            & (import "../instances/prometheus.ncl")
          )
          & {
            user-brittonr.roles.default.settings = brittonr & { credentials_mode = 'socket },
            br-tailnet.roles.peer.settings.credentials_mode = 'socket,
            borgbackup.roles.client.settings.credentials_mode = 'socket,
          }
          & aspen3_instances,
    }
  )
