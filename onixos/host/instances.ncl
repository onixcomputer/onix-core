# Instances that only the systemd-host inventory places: the OnixOS host base and the
# typed replacements for aspen2's NixOS tag files. Values follow aspen2's running
# NixOS configuration (machines/aspen2, inventory/tags) unless a comment says otherwise.
let self_healing = import "../lib/self-healing-boot.ncl" in
let host_root_keys = [
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
]
in
{
  host-base = {
    service = "onixos-host-base",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        hostname = "aspen2",
        domain = "clan",
        timezone = "America/New_York",
        # machines/aspen2/disko.nix: GPT partitions named disk-main-aspen2-{boot,ESP,root}.
        root_device = "/dev/disk/by-partlabel/disk-main-aspen2-root",
        root_fs_type = "ext4",
        filesystems = [
          {
            device = "/dev/disk/by-partlabel/disk-main-aspen2-ESP",
            mount_point = "/boot",
            fs_type = "vfat",
            options = "umask=0077",
          },
        ],
        # GRUB stays: NixOS installed it for BIOS and removable EFI; OnixOS writes its
        # entries and keeps the NixOS grub.cfg behind a submenu.
        # The ESP is 500 MiB with 338 MiB free and NixOS's own kernel lives there; one
        # OnixOS generation is 67 MiB (52.6 initrd + 14.6 kernel), so five would leave
        # no margin and a fill would break NixOS's boot entry too. Two covers the
        # cutover generation and its rollback target.
        # A new generation is a one-shot GRUB trial. A peer acknowledges it
        # only after real, host-key-pinned LAN and Tailscale SSH checks.
        boot_loader = {
          kind = 'grub,
          esp = "/boot",
          timeout = 5,
          generations = 2,
          commit = { enable = true, remote_ack = true, timeout = 300, interval = 5 },
        },
        # linuxPackages_latest at nixpkgs 5adc508 (the kernel NixOS boots).
        kernel_version = "7.3.0",
        # nixos-hardware's framework-desktop module: redistributable firmware and
        # AMD microcode, which the GPU needs.
        firmware = 'amd,
        console = ["ttyS0,115200", "tty0"],
        kernel_params
          | self_healing.KernelPanicAutoRebootParams
          = [
            "zswap.enabled=1",
            "amdgpu.gttsize=49152",
            "ttm.pages_limit=12582912",
            "amd_pstate=active",
            "lsm=landlock,yama,apparmor,bpf",
            "apparmor=1",
            "loglevel=4",
            "panic=10",
          ],
        # r8169's realtek PHY pre-dependency is a softdep, not in modules.dep.
        # Load it explicitly before the initrd-ssh role appends r8169.
        initrd_modules = ["nvme", "ahci", "sd_mod", "virtio_pci", "virtio_blk", "ext4", "realtek"],
        # tun is what tailscaled needs; NixOS's tailscale module loads it (aspen2 has it
        # loaded and /dev/net/tun present).
        kernel_modules = ["amdgpu", "atkbd", "br_netfilter", "bridge", "ctr", "kvm-amd", "loop", "lz4", "lz4_compress", "overlay", "tun", "veth", "xt_nat"],
        # aspen2's LAN is DHCP on enp191s0; the Thunderbolt link keeps its
        # networkd bridge. NixOS's NetworkManager owns enp191s0, but the OnixOS
        # host has no NetworkManager, so networkd must run the DHCP client.
        dhcp_match = ["enp191s0"],
        # NixOS's hosts order with nscd, resolved and nss-mdns (services.avahi.nssmdns4).
        nss_hosts = ["mymachines", "mdns4_minimal", "[NOTFOUND=return]", "resolve", "[!UNAVAIL=return]", "files", "myhostname", "dns"],
        # inventory/tags/common/shared-users.nix copies wheel users' keys to root.
        root_authorized_keys = host_root_keys,
      },
    },
  },

  host-common = {
    service = "host-common",
    roles.host = {
      machines = ["aspen2"],
    },
  },

  host-extra = {
    service = "host-extra",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        # inventory/tags/perf-tuning.nix and machines/aspen2/configuration.nix.
        scx_scheduler = "scx_bpfland",
        # Keep the documented LAN address while the DHCP client also holds its
        # lease for DNS and the default route; 10.10.10.2/28 belongs only to
        # the Thunderbolt bridge rendered by thunderbolt-link.
        static_addresses = [{ interface = "enp191s0", addresses = ["192.168.1.130/24"], gateway = "192.168.1.1" }],
      },
    },
  },

  docker = {
    service = "docker",
    roles.host.machines = ["aspen2"],
  },

  zram = {
    service = "zram",
    roles.host.machines = ["aspen2"],
  },

  thunderbolt-link = {
    service = "thunderbolt-link",
    roles.host.machines = ["aspen2"],
  },

  amd-gpu-exporter = {
    service = "amd-gpu-exporter",
    roles.host.machines = ["aspen2"],
  },

  amd-gpu-runtime = {
    service = "amd-gpu-runtime",
    roles.host.machines = ["aspen2"],
  },

  host-policy = {
    service = "host-policy",
    roles.host = {
      machines = ["aspen2"],
      # machines/aspen2/facter.json: physical RAM, not the replica VM size.
      settings.ram_gb = 64,
    },
  },

  host-tools = {
    service = "host-tools",
    roles.host.machines = ["aspen2"],
  },

  initrd-ssh = {
    service = "initrd-ssh",
    roles.host = {
      machines = ["aspen2"],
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
    roles.host.machines = ["aspen2"],
  },

  binfmt-origin-bpf = {
    service = "binfmt-origin-bpf",
    roles.host = {
      machines = ["aspen2"],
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
      machines = ["aspen2"],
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
        hw_mask = "tpm2",
        require_allowlist = true,
        require_lsm = false,
      },
    },
  },

  # Future-of-All-OS 7-Leap upstream OnixResearch/onixos service modules on aspen2
  onixos-ca-boot = {
    service = "onixos-ca-boot",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        require_verified = false,
      },
    },
  },

  onixos-capability-enforcer = {
    service = "onixos-capability-enforcer",
    roles.default = {
      machines = ["aspen2"],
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
      machines = ["aspen2"],
      settings = {
        iroh_endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
        iroh_only = true,
      },
    },
  },

  onixos-zero-downtime = {
    service = "onixos-zero-downtime",
    roles.default = {
      machines = ["aspen2"],
      settings = {
        require_boot_bless = true,
        require_immutable_code_root = true,
      },
    },
  },

  onixos-self-evolve = {
    service = "onixos-self-evolve",
    roles.default = {
      machines = ["aspen2"],
      settings = {},
    },
  },

  onixos-adopt-gate = {
    service = "onixos-adopt-gate",
    roles.default = {
      machines = ["aspen2"],
      settings = {
        store_root = "/mantle/store",
        require_mantle = true,
      },
    },
  },

  # Waves 2 & 4 Sovereign Noble Multikernel + Aspen-Noble Bridge upstream ServiceModules on aspen2
  onixos-noble-multikernel = {
    service = "onixos-noble-multikernel",
    roles.default = {
      machines = ["aspen2"],
      settings = {
        require_verified = false,
      },
    },
  },

  onixos-aspen-noble-bridge = {
    service = "onixos-aspen-noble-bridge",
    roles.default = {
      machines = ["aspen2"],
      settings = {
        require_live_daemons = false,
      },
    },
  },

  mantle-composefs-store = {
    service = "mantle-composefs-store",
    roles.host = {
      machines = ["aspen2"],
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
      machines = ["aspen2"],
      settings = {
        arch = "x86_64-linux",
        accelerators = ["rocm"],
        iroh_endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
        iroh_only = true,
        aspen_cas_url = "http://127.0.0.1:7780",
        max_concurrent_actions = 8,
      },
    },
  },

  mantle-wasi-runner = {
    service = "mantle-wasi-runner",
    roles.host = {
      machines = ["aspen2"],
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
      machines = ["aspen2"],
      settings = {
        hw_root_kind = 'tpm2,
        credential_dir = "/run/mantle-hw-attest",
        max_ucan_ttl_secs = 300,
        require_ephemeral_ramfs = true,
        require_hw_root = false,
      },
    },
  },

  vllm-cluster-network = {
    service = "vllm-cluster-network",
    roles.host.machines = ["aspen2"],
  },

  rex = {
    service = "rex",
    roles.host.machines = ["aspen2"],
  },

  iroh-fleet = {
    service = "iroh-fleet",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        lan_interface = "enp191s0",
        open_firewall = true,
      },
    },
  },

  kiln-fleet-agent = {
    service = "kiln-fleet-agent",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        user = "brittonr",
        group = "brittonr",
        uid = 1555,
        home = "/home/brittonr",
        herdr_session = "kiln",
        coordinator_url = "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9421",
        iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
        credentials_mode = 'socket,
        worktree_root = "/home/brittonr/.local/state/kiln-fleet/worktrees",
        required_units = [
          "herdr-kiln.service",
          "mantle-rust-cache.service",
          "mantle-cas-http.service",
        ],
      },
    },
  },

  mantle-fleet = {
    service = "mantle-fleet",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        user = "brittonr",
        group = "brittonr",
        uid = 1555,
        home = "/home/brittonr",
        cas_http_enable = true,
        cas_bind_address = "127.0.0.1",
        cas_iroh_bind_address = "192.168.1.130",
        cas_iroh_interface = "enp191s0",
        cas_port = 7780,
        cas_iroh_port = 7781,
        peer_timeout_ms = 1500,
        ucan_enforce = true,
      },
    },
  },

  onixos-builder = {
    service = "onixos-builder",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        user = "brittonr",
        group = "brittonr",
        workspace_dir = "/var/lib/onixos-builder",
      },
    },
  },

  p2p-builder-pool = {
    service = "p2p-builder-pool-host",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        lend_cpus = 4,
        lend_memory = "8G",
        lend_jobs = 2,
        builder_id = "aspen2",
      },
    },
  },

  swarm-worker-toolchain = {
    service = "swarm-worker-toolchain",
    roles.host.machines = ["aspen2"],
  },

  molten-fabric = {
    service = "molten-fabric",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        live_bind = "192.168.1.130:9444",
        lan_interface = "enp191s0",
        trusted_source_gate_pubkeys = [
          "cdd2549a01e9a435a9758e4313a77cab8014a8ec53f94f8ab6ab97e0a7f3e68f",
        ],
      },
    },
  },

  aspen-compute-agent = {
    service = "aspen-compute-agent",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        role = "rdma-inference-voter",
        memory_gib = 64,
        join_jobserver_group = true,
        capabilities = ["rocm", "vulkan", "gpu", "unified-memory", "thunderbolt-rdma", "raft-voter", "x86_64-linux"],
        accelerators = [
          {
            id = "amd-strix-halo-0",
            kind = "amd-radeon-8060s",
            runtime = "rocm-vulkan",
            device = "/dev/dri/renderD128",
            vram_gib = 48,
            unified_memory = true,
          },
        ],
        lan_ipv4 = "192.168.1.130",
        lan_interface = "enp191s0",
        self_endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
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
      machines = ["aspen2"],
      settings = {
        lan_ipv4 = "192.168.1.130",
        lan_interface = "enp191s0",
        self_endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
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

  # Waves 3 & 5 Declarative Noble Runtime Services on aspen2 (x86_64)
  noble-execd = {
    service = "noble-execd",
    roles.host = {
      machines = ["aspen2"],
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
      machines = ["aspen2"],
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
      machines = ["aspen2"],
      settings = {
        mantle_store_dir = "/mantle/store",
        unified_state_dir = "/var/lib/kiln-mantle/state",
        runtime_bin_dir = "/var/lib/noble-runtime/bin",
        data_dir = "/var/lib/noble-iroh-store",
        proof_path = "/run/noble-iroh-store/proof.json",
        author_id = "aspen2",
        peer_exchange = "direct",
        require_ready = false,
      },
    },
  },

  noble-ouroboros = {
    service = "noble-ouroboros",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        mantle_store_dir = "/mantle/store",
        runtime_bin_dir = "/var/lib/noble-runtime/bin",
        store_dir = "/var/lib/noble-ouroboros/store",
        proof_path = "/run/noble-ouroboros/proof.json",
        require_ready = false,
      },
    },
  },

  noble-ucm-store-aspen1 = {
    service = "noble-ucm-store",
    roles.host = {
      machines = ["aspen1"],
      settings = {
        mantle_store_dir = "/mantle/store",
        runtime_bin_dir = "/var/lib/noble-runtime/bin",
        store_dir = "/var/lib/noble-ucm/store",
        bind_addr = "192.168.1.239:9441",
        fleet_json_path = "/etc/kiln/iroh-fleet.json",
        secret_key_file = "/var/lib/noble-ucm/iroh-ed25519.key",
        auto_generate_key = true,
        push_mode = "read-only",
        gc_enable = true,
        gc_keep_last = 64,
        gc_schedule = "daily",
        health_probe_enable = true,
        health_probe_interval = "1m",
        prometheus_textfile_dir = "/var/lib/prometheus-node-exporter-text-files",
      },
    },
  },

  noble-ucm-store = {
    service = "noble-ucm-store",
    roles.host = {
      machines = ["aspen2"],
      settings = {
        mantle_store_dir = "/mantle/store",
        runtime_bin_dir = "/var/lib/noble-runtime/bin",
        store_dir = "/var/lib/noble-ucm/store",
        bind_addr = "192.168.1.130:9441",
        fleet_json_path = "/etc/kiln/iroh-fleet.json",
        secret_key_file = "/var/lib/noble-ucm/iroh-ed25519.key",
        auto_generate_key = true,
        push_mode = "read-only",
        gc_enable = true,
        gc_keep_last = 64,
        gc_schedule = "daily",
        health_probe_enable = true,
        health_probe_interval = "1m",
        prometheus_textfile_dir = "/var/lib/prometheus-node-exporter-text-files",
      },
    },
  },

  noble-ucm-store-aspen3 = {
    service = "noble-ucm-store",
    roles.host = {
      machines = ["aspen3"],
      settings = {
        mantle_store_dir = "/mantle/store",
        runtime_bin_dir = "/var/lib/noble-runtime/bin",
        store_dir = "/var/lib/noble-ucm/store",
        bind_addr = "192.168.1.132:9441",
        fleet_json_path = "/etc/kiln/iroh-fleet.json",
        secret_key_file = "/var/lib/noble-ucm/iroh-ed25519.key",
        auto_generate_key = true,
        push_mode = "read-only",
        gc_enable = true,
        gc_keep_last = 64,
        gc_schedule = "daily",
        health_probe_enable = true,
        health_probe_interval = "1m",
        prometheus_textfile_dir = "/var/lib/prometheus-node-exporter-text-files",
      },
    },
  },
}
