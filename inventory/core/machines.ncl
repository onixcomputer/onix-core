# Machine inventory — source of truth.
#
# Defines every machine, its tags, and deployment targets.
# Validated by Nickel contracts at export time.
#
# Workflow:
#   1. Edit this file
#   2. Run: ncl export inventory/core/machines.ncl
#   3. Contracts are checked during export — typos and missing fields fail immediately
#   4. Commit .ncl
#
let { Machines, .. } = import "contracts.ncl" in

{
  machines = {
    # ========== Laptops ==========

    britton-fw = {
      name = "britton-fw",
      system = "x86_64-linux",
      tags = [
        "hm-laptop",
        "boot-partition-gc",
        "ssd-optimization",
        "perf-tuning",
        "printing",
        "dev",
        "laptop",
        "laptop-input",
        "greeter",
        "audio",
        "airplay",
        "grub-theme",
        "remote-builders",
        "xdg-portal",
        "prometheus",
        "monitoring",
        "homepage-server",
        "static-test",
        "static-demo",
        "tailnet-brittonr",
        "openpgp",
        "password-manager",
        "typst",
        "llm-client",
        "qwen-code-client",
        "cross-compile",
        "creative",
        "docker",
        "taskwarrior",
        "backup",
        "syncthing",
      ],
      deploy.targetHost = "root@britton-fw",
    },

    bonsai = {
      name = "bonsai",
      system = "x86_64-linux",
      tags = [
        "hm-laptop",
        "boot-partition-gc",
        "ssd-optimization",
        "perf-tuning",
        "printing",
        "dev",
        "laptop",
        "laptop-input",
        "greeter",
        "audio",
        "airplay",
        "grub-theme",
        "remote-builders",
        "xdg-portal",
        "prometheus",
        "monitoring",
        "homepage-server",
        "tailnet-brittonr",
        "openpgp",
        "password-manager",
        "typst",
        "llm-client",
        "qwen-code-client",
        "cross-compile",
        "creative",
        "taskwarrior",
        "udev-rules",
        "gaming",
        "backup",
        "syncthing",
      ],
      deploy.targetHost = "root@100.126.162.16",
    },

    # ========== Servers ==========

    aspen1 = {
      name = "aspen1",
      system = "x86_64-linux",
      addresses.lan = "10.10.10.1",
      tags = [
        "llm-client",
        "hm-server",
        "boot-partition-gc",
        "minimal-docs",
        "ssd-optimization",
        "perf-tuning",
        "docker",
        "tailnet-brittonr",
        "dev",
        "prometheus",
        "monitoring",
        "homepage-server",
        "amd-gpu",
        "initrd-ssh",
        "remote-builders",
        "gpu-unified-memory",
        "thunderbolt-link",
        "vllm-cluster-network",
        "swarm-news",
        "aspen-direct-stream",
        "cloud-hypervisor-host",
        "molten-raft-cohort-host",
      ],
      deploy.targetHost = "root@aspen1.local",
      # Build on the desktop instead of the target: the target's root cannot
      # fetch GitHub-SSH inputs and cargo deps (octet's bounded-exec, the
      # private molten flake input) during eval. Clan resolves a bare
      # buildHost to root@, and the desktop's root has no GitHub key either,
      # so build as brittonr, like aspen3.
      deploy.buildHost = "brittonr@britton-desktop",
    },

    aspen2 = {
      name = "aspen2",
      system = "x86_64-linux",
      addresses.lan = "10.10.10.2",
      tags = [
        "hm-server",
        "boot-partition-gc",
        "minimal-docs",
        "ssd-optimization",
        "perf-tuning",
        "docker",
        "tailnet-brittonr",
        "dev",
        "prometheus",
        "monitoring",
        "homepage-server",
        "amd-gpu",
        "initrd-ssh",
        "remote-builders",
        "backup",
        "gpu-unified-memory",
        "thunderbolt-link",
        "vllm-cluster-network",
      ],
      # The bare aspen2 name no longer resolves; the live tailscale device is
      # aspen2-1. Pin the deploy target to its tailscale address like aspen3.
      deploy.targetHost = "root@100.82.25.30",
      deploy.buildHost = "brittonr@britton-desktop",
    },

    aspen3 = {
      name = "aspen3",
      system = "x86_64-linux",
      addresses.lan = "192.168.1.132",
      tags = [
        "hm-laptop",
        "boot-partition-gc",
        "ssd-optimization",
        "perf-tuning",
        "printing",
        "dev",
        "laptop",
        "laptop-input",
        "greeter",
        "audio",
        "airplay",
        "grub-theme",
        "remote-builders",
        "xdg-portal",
        "prometheus",
        "monitoring",
        "tailnet-brittonr",
        "openpgp",
        "password-manager",
        "typst",
        "llm-client",
        "qwen-code-client",
        "cross-compile",
        "creative",
        "docker",
        "taskwarrior",
        "backup",
        "syncthing",
        "amd-gpu",
        "gaming",
        "swarm-news",
        # aspen3 hosts molten-vm-a3-1, one of the three voters of the
        # production Raft cohort (inventory/tags/molten-raft-cohort.json);
        # dropping these tags would break the cohort's quorum.
        "cloud-hypervisor-host",
        "molten-raft-cohort-host",
      ],
      # aspen3's tailscale device registers as `aspen3-1`; the bare `aspen3`
      # name does not resolve to this host on the deploy LAN. Pin the deploy
      # target to the same tailscale address the service mesh uses.
      deploy.targetHost = "root@100.108.13.4",
      # Clan resolves a bare buildHost to root@. The desktop's root has no
      # GitHub key, so evaluation cannot fetch octet's GitHub-SSH cargo deps
      # (bounded-exec). brittonr's SSH key reaches both GitHub and aspen3's
      # root for the closure copy.
      deploy.buildHost = "brittonr@britton-desktop",
    },

    # ========== Headless compute/control-plane server ==========

    # britton-desktop runs Kiln, Underclass, the Qwen P150x2 service, swarms,
    # Radicle, RustFS, Kache, Molten VMs and Nix builds. It has no graphical
    # session; aspen3 is the daily driver.
    britton-desktop = {
      name = "britton-desktop",
      system = "x86_64-linux",
      addresses.lan = "britton-desktop",
      tags = [
        "boot-partition-gc",
        "ssd-optimization",
        "perf-tuning",
        "dev",
        "omnibin",
        "tenstorrent",
        "prometheus",
        "monitoring",
        "homepage-server",
        "traefik-desktop",
        "static-test",
        "static-demo",
        "docker",
        "llm-client",
        "llm",
        "password-manager",
        "cross-compile",
        "udev-rules",
        "taskwarrior",
        "initrd-ssh",
        "remote-builders",
        "backup",
        "syncthing",
        "thunderbolt-link",
        "swarm-news",
        "aspen-direct-stream",
        "airplay",
        "cloud-hypervisor-host",
        "molten-raft-cohort-host",
      ],
      deploy.targetHost = "root@britton-desktop.clan",
    },

    # ========== Native GB10 Sparks ==========

    spark-e442 = {
      name = "spark-e442",
      system = "aarch64-linux",
      addresses.lan = "192.168.1.244",
      tags = ["kindling-spark"],
      deploy = {
        targetHost = "brittonr@192.168.1.244",
        buildHost = "localhost",
      },
    },

    spark-6d1b = {
      name = "spark-6d1b",
      system = "aarch64-linux",
      addresses.lan = "192.168.1.233",
      tags = ["kindling-spark"],
      deploy = {
        targetHost = "brittonr@192.168.1.233",
        buildHost = "localhost",
      },
    },

    spark-a0a0 = {
      name = "spark-a0a0",
      system = "aarch64-linux",
      addresses.lan = "192.168.1.234",
      tags = ["kindling-spark"],
      deploy = {
        targetHost = "brittonr@192.168.1.234",
        buildHost = "localhost",
      },
    },

    # ========== SBCs ==========

    pine = {
      name = "pine",
      system = "aarch64-linux",
      tags = [
        "hm-server",
        "minimal-docs",
        "pinenote",
        "tailnet-brittonr",
        "dev",
      ],
      deploy.targetHost = "root@pine",
      deploy.buildHost = "britton-desktop",
    },

    # ========== VMs ==========

    utm-vm = {
      name = "utm-vm",
      system = "aarch64-linux",
      tags = [
        "hm-server",
        "minimal-docs",
        "ssd-optimization",
        "dev",
      ],
      deploy.targetHost = "root@utm-vm",
    },

    # ========== Cloud Hypervisor VMs ==========

    chv-dev1 = {
      name = "chv-dev1",
      system = "x86_64-linux",
      tags = [
        "cloud-hypervisor-guest",
        "minimal-docs",
      ],
      deploy = {
        targetHost = "root@172.16.0.10",
        buildHost = "britton-desktop",
      },
    },

    chv-dev2 = {
      name = "chv-dev2",
      system = "x86_64-linux",
      tags = [
        "cloud-hypervisor-guest",
        "minimal-docs",
      ],
      deploy = {
        targetHost = "root@172.16.0.11",
        buildHost = "britton-desktop",
      },
    },

    chv-dev3 = {
      name = "chv-dev3",
      system = "x86_64-linux",
      tags = [
        "cloud-hypervisor-guest",
        "minimal-docs",
      ],
      deploy = {
        targetHost = "root@172.16.0.12",
        buildHost = "britton-desktop",
      },
    },

    # ========== Molten raft cohort guests (docs/molten-raft-cohort.md) ==========
    # Cloud Hypervisor VMs on routed per-host subnets; the hosts route the
    # other subnets over the LAN, so these targets are reachable from
    # britton-desktop. Build as brittonr: root on the desktop has no GitHub
    # key for the private molten input.

    molten-vm-bd1 = {
      name = "molten-vm-bd1",
      system = "x86_64-linux",
      tags = ["cloud-hypervisor-guest", "minimal-docs", "molten-raft-cohort"],
      deploy = {
        targetHost = "root@172.16.0.21",
        buildHost = "brittonr@britton-desktop",
      },
    },

    molten-vm-bd2 = {
      name = "molten-vm-bd2",
      system = "x86_64-linux",
      tags = ["cloud-hypervisor-guest", "minimal-docs", "molten-raft-cohort"],
      deploy = {
        targetHost = "root@172.16.0.22",
        buildHost = "brittonr@britton-desktop",
      },
    },

    molten-vm-a1-1 = {
      name = "molten-vm-a1-1",
      system = "x86_64-linux",
      tags = ["cloud-hypervisor-guest", "minimal-docs", "molten-raft-cohort"],
      deploy = {
        targetHost = "root@172.16.1.21",
        buildHost = "brittonr@britton-desktop",
      },
    },

    molten-vm-a1-2 = {
      name = "molten-vm-a1-2",
      system = "x86_64-linux",
      tags = ["cloud-hypervisor-guest", "minimal-docs", "molten-raft-cohort"],
      deploy = {
        targetHost = "root@172.16.1.22",
        buildHost = "brittonr@britton-desktop",
      },
    },

    molten-vm-a3-1 = {
      name = "molten-vm-a3-1",
      system = "x86_64-linux",
      tags = ["cloud-hypervisor-guest", "minimal-docs", "molten-raft-cohort"],
      deploy = {
        targetHost = "root@172.16.2.21",
        buildHost = "brittonr@britton-desktop",
      },
    },

    # ========== macOS ==========

    britton-air = {
      name = "britton-air",
      system = "aarch64-darwin",
      machineClass = "darwin",
      addresses.lan = "192.168.1.60",
      tags = [],
      # Tailscale address (brittonrs-macbook-air), reachable off the home LAN.
      deploy.targetHost = "root@100.70.100.40",
    },

    # ========== Native Apple Silicon NixOS ==========

    britton-mac-pro = {
      name = "britton-mac-pro",
      system = "aarch64-linux",
      addresses.lan = "192.168.86.43",
      tags = [],
      deploy = {
        # r[impl onix.britton-mac-pro.tailnet-management]
        # Use the tailnet peer; addresses.lan remains the explicit USB fallback.
        targetHost = "root@100.106.23.67",
        buildHost = "localhost",
      },
    },
  },
} | Machines
