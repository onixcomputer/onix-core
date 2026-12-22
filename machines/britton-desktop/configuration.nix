{
  config,
  lib,
  pkgs,
  inputs,
  self,
  ...
}:
let
  # r[impl onix.radicle_replica.personal_persistence]
  # r[impl onix.radicle_replica.personal_listener]
  personalRadicleUserName = "brittonr";
  personalRadicleUserUid = config.users.users.${personalRadicleUserName}.uid;
  personalRadicleUserSliceName = "user-${toString personalRadicleUserUid}";
  managedRadicleNodePort = config.services.radicle.node.listenPort;
  managedRadicleNodeBindRule = "tcp:${toString managedRadicleNodePort}";
  privateSeaglassRid = "rad:z3xXXCQXCTquvAawh41YYs8yC8xmk";
  privateSeaglassStorageName = lib.removePrefix "rad:" privateSeaglassRid;
  privateSeaglassRevision = "44ed329b09e472aa12866c8dceedbfb3526b25a1";
  privateSeaglassIdentityRevision = "34622578746c320714509e309233fc7df051d202";
  personalRadicleHome = "/home/${personalRadicleUserName}/.radicle";
  personalRadicleNodeId = "z6MksnXbFoE8zkCkGWhHc8zuxpnEUhrJHv2KECRV4GSv9gkx";
  managedRadicleHome = "/var/lib/radicle";
  seaglassReplicationServiceName = "radicle-seaglass-replicate";
  seaglassReplicationAttempts = 24;
  seaglassReplicationRetryDelay = 5;
  seaglassReplicationConnectTimeout = "30s";
  seaglassReplicationFetchTimeout = "2min";
  seaglassReplicationCommand = pkgs.writeShellApplication {
    name = "radicle-seaglass-replicate";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gitMinimal
      pkgs.gnused
      pkgs.radicle-node
    ];
    text = ''
      attempt=1
      personal_address=""
      while [ "$attempt" -le ${toString seaglassReplicationAttempts} ]; do
        node_status="$(
          RAD_HOME=${lib.escapeShellArg personalRadicleHome} \
          RAD_SOCKET=${lib.escapeShellArg "${personalRadicleHome}/node/control.sock"} \
          rad node status 2>/dev/null || true
        )"
        personal_address="$(
          printf '%s\n' "$node_status" \
            | sed -nE 's/.*listening for inbound connections on ([^ ]+)\.$/\1/p' \
            | tail -n 1
        )"
        if [ -n "$personal_address" ]; then
          break
        fi
        sleep ${toString seaglassReplicationRetryDelay}
        attempt=$((attempt + 1))
      done

      if [ -z "$personal_address" ]; then
        echo "personal Radicle node address did not become available" >&2
        exit 1
      fi

      RAD_HOME=${lib.escapeShellArg managedRadicleHome} \
        rad node connect \
          --timeout ${lib.escapeShellArg seaglassReplicationConnectTimeout} \
          ${lib.escapeShellArg personalRadicleNodeId}@"$personal_address"

      RAD_HOME=${lib.escapeShellArg managedRadicleHome} \
        rad seed \
          --scope all \
          --from ${lib.escapeShellArg personalRadicleNodeId} \
          --timeout ${lib.escapeShellArg seaglassReplicationFetchTimeout} \
          ${lib.escapeShellArg privateSeaglassRid}

      repository_path=${lib.escapeShellArg "${managedRadicleHome}/storage/${privateSeaglassStorageName}"}
      test -d "$repository_path"
      git --git-dir="$repository_path" cat-file -e ${lib.escapeShellArg "${privateSeaglassRevision}^{commit}"}
      observed_identity="$(git --git-dir="$repository_path" rev-parse refs/rad/id)"
      test "$observed_identity" = ${lib.escapeShellArg privateSeaglassIdentityRevision}
      echo "replicated the reviewed Seaglass revision into managed Radicle storage"
    '';
  };
  kilnMaxRunTime = "2h";
  kilnExecutablePath = lib.makeBinPath [
    pkgs.coreutils
    pkgs.gitMinimal
  ];
  kilnNixArgumentCount = 4;
  kilnArtifactSource = inputs.cairn.inputs.artifact;
  kilnNixCommand = pkgs.writeShellApplication {
    name = "seaglass-kiln-nix";
    text = ''
      expected_argument_count=${toString kilnNixArgumentCount}
      if [ "$#" -ne "$expected_argument_count" ]; then
        echo "expected the fixed Kiln Nix argument contract" >&2
        exit 1
      fi
      if [ "$1" != "flake" ] || [ "$2" != "check" ] || [ "$3" != "--no-update-lock-file" ]; then
        echo "refusing an unexpected Kiln Nix command" >&2
        exit 1
      fi

      exec ${pkgs.nix}/bin/nix flake check --no-update-lock-file \
        --override-input cairn/artifact path:${kilnArtifactSource} \
        "$4"
    '';
  };
  kilnConcurrentAdapters = 1;
  bytesPerMebibyte = 1024 * 1024;
  kilnMaxOutputMebibytes = 8;
  kilnMaxOutputBytes = kilnMaxOutputMebibytes * bytesPerMebibyte;
  kilnMemoryMax = "24G";
  kilnCpuQuota = "800%";
  kilnReportDirectory = "/var/lib/radicle-ci/reports";
  kilnReportHostname = "ci.onix.computer";
  kilnReportUrlPrefix = "/reports";
  kilnReportBaseUrl = "https://${kilnReportHostname}${kilnReportUrlPrefix}";
  kilnReportServerName = "radicle-ci-reports";
  kilnReportServerBindAddress = "127.0.0.1";
  kilnReportServerPort = 8990;
  kilnReportServerUser = "radicle";
  kilnReportServerGroup = "radicle";
  kilnReportServerRestartDelay = "5s";
  kilnReportServerMemoryMax = "256M";
  kilnReportServerCpuQuota = "100%";
  kilnReportTailnetSourceRange = "100.64.0.0/10";
  kilnReportStripPrefixMiddleware = "${kilnReportServerName}-strip-prefix";
  kilnReportTailnetMiddleware = "${kilnReportServerName}-tailnet-only";
  kilnReportRouterRule = "Host(`${kilnReportHostname}`) && (Path(`${kilnReportUrlPrefix}`) || PathPrefix(`${kilnReportUrlPrefix}/`))";
  kilnReportBackendUrl = "http://${kilnReportServerBindAddress}:${toString kilnReportServerPort}";

  llamaCpuPkg = pkgs.llama-cpp;
  supraStateDirectory = "llamacpp-server-supra-router";
  supraStateDir = "/var/lib/${supraStateDirectory}";
  supraModelsDir = "${supraStateDir}/models";
  supraModelPath = "${supraModelsDir}/supra-router-51m.gguf";
  supraApiPort = 13306;
  supraContextSize = 5120;
  supraGpuLayerCount = 0;
  supraWorkerThreads = 4;
  supraBatchSize = 512;
  supraParallelSlots = 1;
  supraRestartDelaySeconds = 10;
  supraStateDirectoryMode = "0755";
  supraModelFileMode = "0644";

  tenstorrentPackages = import ../../pkgs/tenstorrent-compat { inherit inputs pkgs; };
  ttMetaliumPackage = tenstorrentPackages.llama-cpp-metalium;
  ttMetalPackage = tenstorrentPackages.tt-metal;
  ttMetaliumRuntimeRoot = "${ttMetalPackage}/libexec/tt-metalium";
  ttP150x2MeshDescriptor = "${ttMetaliumRuntimeRoot}/tt_metal/fabric/mesh_graph_descriptors/p150_x2_mesh_graph_descriptor.textproto";
  vibeThinkerServiceName = "llamacpp-server-vibethinker-britton-desktop";
  vibeThinkerUnitName = "${vibeThinkerServiceName}.service";
  p150LlamaServiceName = "docker-tt-inference-server-llama-3-1-8b-instruct-p150";
  p150LlamaUnitName = "${p150LlamaServiceName}.service";
  qwenServiceName = "qwen38-p150x2";
  qwenUnitName = "${qwenServiceName}.service";
  qwenModelRevision = "1d4bf0f2ff6012fd82039f2fa52739d0dd7c60c0";
  qwenListenAddress = "127.0.0.1";
  qwenApiPort = 8000;
  # Both Qwen admission receipts in tenstorrent.nix bind the package and the
  # execution identity below. That package was built with the nixpkgs revision
  # the tenstorrent.nix flake locks (8bb9ed7f), not this host's nixpkgs, so
  # evaluate the same overlay against that pin. Do not substitute this host's
  # repaired tt-metal: the admitted package carries the upstream runtime.
  qwen38AdmittedPath = "/nix/store/aj5wfbg0slndcp7szj9h9jggqczli77c-qwen38-0.1.0";
  qwen38AdmittedPkgs = import inputs.nixpkgs-qwen38-admitted {
    system = pkgs.stdenv.hostPlatform.system;
    overlays = [ inputs.tenstorrent-nix.overlays.default ];
  };
  qwen38AdmittedPackage = qwen38AdmittedPkgs.qwen38;
  # The imported host fragment owns the served limits; read them back so the
  # host guide below cannot drift from the unit it documents.
  qwenMaximumSequenceLength = config.hardware.tenstorrent.qwen38.maximumSequenceLength;
  qwenMaximumGenerationTokens = config.hardware.tenstorrent.qwen38.maximumGenerationTokens;
  ttWkv7DiagnosticDevicePath = "/dev/tenstorrent/1";
  ttWkv7OwnerControlUser = "brittonr";
  ttWkv7OwnerControlCommandName = "ttwkv7-owner-control";
  ttWkv7OwnerControlSystemctl = "${config.systemd.package}/bin/systemctl";
  ttWkv7OwnerControlLsof = "${pkgs.lsof}/bin/lsof";
  ttWkv7OwnerControlSudoCommands = [
    {
      command = "${ttWkv7OwnerControlSystemctl} stop ${qwenUnitName}";
      options = [ "NOPASSWD" ];
    }
    {
      command = "${ttWkv7OwnerControlSystemctl} start ${qwenUnitName}";
      options = [ "NOPASSWD" ];
    }
    {
      command = "${ttWkv7OwnerControlLsof} ${ttWkv7DiagnosticDevicePath}";
      options = [ "NOPASSWD" ];
    }
  ];
  vibeThinkerStateDirectory = vibeThinkerServiceName;
  vibeThinkerModelPath = "/var/lib/${vibeThinkerStateDirectory}/models/VibeThinker-3B.Q8_0.gguf";
  ttBenchmarkServiceName = "tt-vibethinker-benchmark";
  ttBenchmarkUnitName = "${ttBenchmarkServiceName}.service";
  ttBenchmarkStateDirectory = ttBenchmarkServiceName;
  ttBenchmarkStateDir = "/var/lib/${ttBenchmarkStateDirectory}";
  ttBenchmarkCacheDirectory = ttBenchmarkServiceName;
  ttBenchmarkCacheDir = "/var/cache/${ttBenchmarkCacheDirectory}";
  ttBenchmarkLogsDirectory = ttBenchmarkServiceName;
  ttBenchmarkLogsDir = "/var/log/${ttBenchmarkLogsDirectory}";
  ttBenchmarkLatestSummary = "${ttBenchmarkStateDir}/latest-summary.json";
  ttBenchmarkQwenRestoreMarker = "/run/${ttBenchmarkServiceName}-restore-qwen";
  ttBenchmarkSuccessMarker = "/run/${ttBenchmarkServiceName}-last-run-succeeded";
  ttBenchmarkInspectorPort = 50061;
  ttBenchmarkStateDirectoryMode = "0755";
  ttBenchmarkCore = tenstorrentPackages.tt-vibethinker-bench;
  ttBenchmarkOrchestrator = pkgs.writeShellApplication {
    name = "tt-vibethinker-benchmark-orchestrator";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      restore_qwen() {
        if test -f ${lib.escapeShellArg ttBenchmarkQwenRestoreMarker}; then
          echo "Restoring ${qwenUnitName}"
          systemctl start ${lib.escapeShellArg qwenUnitName}
          rm -f ${lib.escapeShellArg ttBenchmarkQwenRestoreMarker}
        fi
      }

      trap restore_qwen EXIT HUP INT TERM
      rm -f ${lib.escapeShellArg ttBenchmarkSuccessMarker}

      if test -f ${lib.escapeShellArg ttBenchmarkQwenRestoreMarker}; then
        echo "Recovering Qwen from an interrupted earlier benchmark"
        restore_qwen
      fi

      if systemctl is-active --quiet ${lib.escapeShellArg qwenUnitName}; then
        touch ${lib.escapeShellArg ttBenchmarkQwenRestoreMarker}
        systemctl stop ${lib.escapeShellArg qwenUnitName}
      fi

      ${lib.getExe ttBenchmarkCore} \
        --llama-bench ${lib.escapeShellArg "${ttMetaliumPackage}/bin/llama-bench"} \
        --model ${lib.escapeShellArg vibeThinkerModelPath} \
        --output-root ${lib.escapeShellArg ttBenchmarkStateDir} \
        --cache-root ${lib.escapeShellArg ttBenchmarkCacheDir} \
        --logs-root ${lib.escapeShellArg ttBenchmarkLogsDir} \
        --mesh-descriptor ${lib.escapeShellArg ttP150x2MeshDescriptor} \
        --inspector-port ${toString ttBenchmarkInspectorPort}

      touch ${lib.escapeShellArg ttBenchmarkSuccessMarker}
    '';
  };
  ttBenchmarkCommand = pkgs.writeShellApplication {
    name = "tt-vibethinker-bench";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      if test "$(id -u)" -ne 0; then
        echo "Run this benchmark as root: sudo tt-vibethinker-bench" >&2
        exit 1
      fi

      rm -f ${lib.escapeShellArg ttBenchmarkSuccessMarker}
      systemctl start ${lib.escapeShellArg ttBenchmarkUnitName}
      if ! test -f ${lib.escapeShellArg ttBenchmarkSuccessMarker}; then
        echo "${ttBenchmarkServiceName} did not complete a new validated run" >&2
        exit 1
      fi
      if ! test -f ${lib.escapeShellArg ttBenchmarkLatestSummary}; then
        echo "Benchmark completed without publishing ${ttBenchmarkLatestSummary}" >&2
        exit 1
      fi
      cat ${lib.escapeShellArg ttBenchmarkLatestSummary}
    '';
  };
  ttWkv7OwnerControl = tenstorrentPackages.ttwkv7-owner-control.override {
    ownerUnit = qwenUnitName;
    devicePath = ttWkv7DiagnosticDevicePath;
  };
  # The tenstorrent.nix cbfcab9025869cd9da9c2c204eac430b510ae4a1 diagnostic patch
  # predates TT-Metal 0.77.0's dispatch changes. Rebase its full instrumentation
  # only for this evidence runtime; keep the production tt-metal untouched.
  ttMetalFetchQueueDiagnostics = ttMetalPackage.overrideAttrs (previous: {
    pname = "${previous.pname}-fetch-queue-diagnostics";
    patches = (previous.patches or [ ]) ++ [ ../../pkgs/tt-metal-fetch-queue-diagnostics.patch ];
  });
  rwkv7P150x2DiagnosticRuntime = tenstorrentPackages.rwkv7-p150x2-runtime.override {
    tt-metal = ttMetalFetchQueueDiagnostics;
    fetchQueueDiagnostics = true;
  };
  # r[impl onix.tenstorrent.native_runtime.rwkv7_p150x2.production_observation]
  rwkv7P150x2Runtime = tenstorrentPackages.rwkv7-p150x2-runtime;
  rwkv7P150x2Evidence = tenstorrentPackages.rwkv7-p150x2-evidence.override {
    diagnosticDeviceRuntime = rwkv7P150x2DiagnosticRuntime;
  };
in
{
  imports = [
    ../../inventory/tags/common/herdr-iroh.nix
    ./build-storage.nix
    ./backup-scope.nix
    ./collie-serve.nix
    ./speculative-coexec.nix
    ../../modules/swarm-news/site.nix
    ../../modules/kiln-fleet/agent-host.nix
    ../../modules/kiln-fleet/coordinator.nix
    ../../modules/kiln-fleet/cluster.nix
    ../../modules/kiln-fleet/worker-daemon.nix
    ../../modules/kiln-factory/default.nix
    inputs.molten.nixosModules.molten
    ../../modules/molten-node/default.nix
    ../../modules/slurm
    ../../modules/pi-branchfs/nixos.nix
    ../../modules/drift-rustfs/nixos.nix
    inputs.tenstorrent-nix.nixosModules.default
    # The reviewed host fragment owns the served model row (the pinned
    # snapshot, the 131072/8192 token limits, the b8 continuous-slot
    # scheduler, the prefix cache, sampled fusion), the two competing owner
    # units, and the single tt-model-owner grant.
    inputs.tenstorrent-nix.nixosModules."qwen38-tt-model-switch"
  ];

  services.drift-rustfs.enable = true;

  # 3-node Molten Raft HA cluster coordinator (genesis bootstrap seed).
  onix.kilnFleet.cluster.enable = true;

  # Continuous `kiln-web-service worker-daemon` (self-CI runner + kiln/ci-shadow
  # publisher) for OnixResearch/kiln (`kiln-self-ci-v2`), pinned to the reviewed
  # `kiln.web-worker.v2` profile enrolled in `~/.config/kiln/web-service/service.json`.
  onix.kilnFleet.workerDaemon = {
    enable = true;
    profilePath = "/home/brittonr/.config/kiln/web-service/worker-v2.json";
    identity = "dcf18ce5525a695c133f3f4db6e5ffe48809d9652ce889779b40c7e244a4b72e";
    pollMs = 2000;
    shadowPublication = {
      enable = true;
      shadowOnly = true;
      watchRef = "refs/heads/main";
      repository = "OnixResearch/kiln";
      developerProfilePath = "/home/brittonr/.config/kiln/web-service/developer.json";
      developerIdentity = "307fb975aa2b2752812aff228918f2db52380cc62c5e5751fc1a2fccbd16b5b2";
      tokenFile = "/home/brittonr/.config/kiln/web-service/credentials/github-shadow.token";
    };
  };

  # Serving any other derivation would miss the receipts the deploy guard and
  # the switch both require. Fail the evaluation instead.
  assertions = [
    {
      assertion = qwen38AdmittedPackage.outPath == qwen38AdmittedPath;
      message = "the served Qwen package must evaluate to the admitted build ${qwen38AdmittedPath}";
    }
  ];

  # nixpkgs.config merges by attribute, so one module's
  # permittedInsecurePackages replaces another's: hermes-gateway's olm entry
  # loses to the RustFS modules' minio-client entry. The removed creative tag
  # admitted these through its predicate; keep exactly the same admissions:
  # libolm for hermes-matrix-gateway (acceptInsecureLibolm), the Electron and
  # LibreWolf builds the hm-desktop GUI profiles still install, and every
  # module-scoped exact-version entry. The predicate receives mkDerivation
  # attributes, which may carry only pname and version.
  nixpkgs.config.allowInsecurePredicate =
    let
      admitted = [
        "olm-3.2.16"
        "electron-39.8.10"
        "librewolf"
        "librewolf-151.0.2-1"
        "librewolf-unwrapped-151.0.2-1"
        "libsoup-2.74.3"
      ];
      nameWithVersion =
        pkg: pkg.name or (if pkg ? pname && pkg ? version then "${pkg.pname}-${pkg.version}" else "");
    in
    pkg:
    builtins.elem (nameWithVersion pkg) (
      admitted ++ (config.nixpkgs.config.permittedInsecurePackages or [ ])
    );

  hardware = {
    # r[impl onix.tenstorrent.p150x2_qwen.deployment]
    # r[impl onix.tenstorrent.p150x2_qwen.contract]
    # r[impl onix.tenstorrent.p150x2_qwen.exclusivity]
    tenstorrent = {
      enable = true;
      driverPackage = config.boot.kernelPackages.tt-kmd;
      descriptorPackage = ttMetalPackage;
      accessPolicy = "permissive";
      meshName = "p150_x2";
      qwen38 = {
        enable = true;
        # The admitted build, not a rebuild of this tree: the receipt guard
        # refuses any other package. See qwen38AdmittedPackage.
        package = qwen38AdmittedPackage;
        listenAddress = qwenListenAddress;
        port = qwenApiPort;
      };
    };

    # AMD 9950X3D: microcode updates + P-State active mode.
    # Active mode lets firmware rank cores across the asymmetric CCDs.
    cpu.amd.updateMicrocode = true;
  };

  networking = {
    hostName = "britton-desktop";
    resolvconf.extraConfig = ''
      name_servers="1.1.1.1 8.8.8.8"
    '';
  };

  time.timeZone = "America/New_York";
  time.hardwareClockInLocalTime = true; # Prevent time sync issues with Windows

  users.users.brittonr = {
    linger = true;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII6Mya4qU+UPAe2FUnR9L+s1Ny8MkZSA14X+aiGRJV/g id_bd"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICmUkgxD4TMuj6NNzwv3Vns70Zj7EmMWVgTYVp89LPDu herdr-mobile"
    ];
  };

  # MemoryLow lets brittonr's session claim protected memory. cgroup v2 caps a
  # scope's memory.low at its ancestors' protection, so without these a VM
  # runner's `systemd-run --user --scope -p MemoryLow=…` protects nothing; with
  # them (and memory_recursiveprot) the Redox proof guests keep their working
  # set when other projects push this host into swap.
  systemd.slices.${personalRadicleUserSliceName}.sliceConfig = {
    SocketBindDeny = managedRadicleNodeBindRule;
    MemoryLow = "6G";
  };
  systemd.slices.user.sliceConfig.MemoryLow = "6G";
  systemd.services."user@".serviceConfig.MemoryLow = "6G";

  # Headless control plane on a 60 GiB host. Bulk work (Nix builds and the
  # Kiln-dispatched agent session) runs in agents.slice, bounded below the
  # host's RAM and weighted below other services. system.slice carries the
  # protection that the control-plane units below claim: cgroup v2 caps a
  # child's memory.low at its ancestors' protection, as with user.slice above.
  systemd.slices.agents = {
    description = "Bounded slice for builds and dispatched agents";
    sliceConfig = {
      CPUWeight = 50;
      IOWeight = 50;
      MemoryHigh = "32G";
      MemoryMax = "40G";
    };
  };
  systemd.slices.system.sliceConfig.MemoryLow = "4G";

  nix.settings = {
    # Enable experimental features for uid-range support and Nix build cgroups.
    experimental-features = [
      "auto-allocate-uids"
      "cgroups"
    ];
    auto-allocate-uids = true;

    # Local Nix budget for the Ryzen 9 9950X3D: 4 concurrent derivations × 4
    # build cores = 16 build threads, leaving half of the 32 hardware threads
    # for Kiln, Underclass, the model services and SSH sessions. Increase only
    # for intentional batch/off-hours builds or remote-builder-only workflows.
    max-jobs = 4;
    cores = 4;
    use-cgroups = true;

    # System features for NixOS container tests
    system-features = [
      "uid-range"
      "kvm"
      "nixos-test"
      "big-parallel"
    ];

    # aspen1 (100.100.103.95:39400) is offline; drop unreachable Tailscale
    # extra-substituters on britton-desktop and query cache.nixos.org first
    # with deduplicated caches so Nix path probes and builds do not stall.
    substituters = lib.mkForce [
      "https://cache.nixos.org/"
      "https://nix-community.cachix.org"
      "https://devenv.cachix.org"
      "https://cache.dataaturservice.se/spectrum/"
    ];
    extra-substituters = lib.mkForce [ ];
  };

  boot = {
    kernelParams = [
      "amd_pstate=active"
      # Cap the ZFS ARC at 10 GiB. Uncapped, it grew to most of the 60 GiB
      # and pushed services and builds into swap.
      "zfs.zfs_arc_max=10737418240"
      # Disable OpenZFS block cloning (copy_file_range -> zfs_clone_range).
      # On Linux 6.18.60 + zfs-kmod 2.4.4, cross-dataset copy_file_range from
      # kache deadlocked write_inode_now/folio_wait_writeback against
      # flush-zfs, pinning dirty pages above vm.dirty_ratio and wedging
      # systemd-journald, sshd, and rex.
      "zfs.zfs_bclone_enabled=0"
    ];
    kernel.sysctl = {
      "kernel.perf_event_paranoid" = -1;
      # Allow emergency sync (16) + remount-ro (32) + immediate reboot (128)
      # via SysRq if a kernel writeback hang blocks normal shutdown.
      "kernel.sysrq" = 176;
    };
    kernelPackages = pkgs.linuxPackages_6_18;
    kernelPatches = [
      {
        name = "btusb-foxconn-mt7925-e13a";
        patch = ../../patches/linux-btusb-foxconn-mt7925-e13a.patch;
      }
    ];
    loader = {
      timeout = 1;
      grub = {
        timeoutStyle = "menu";
        enable = true;
        device = "nodev";
        efiSupport = true;
        configurationLimit = 5;
        extraEntries = ''
          menuentry "Reboot" {
            reboot
          }
        '';
      };
    };
  };

  services = {
    # r[impl onix.backup.no_local_snapshots]
    # No local ZFS snapshot retention: off-machine copies come from Borg
    # (aspen1) and the encrypted Restic archives on Drive.
    zfs.autoSnapshot.enable = lib.mkForce false;

    chrony.enable = true;

    # r[impl onix.workstation_scheduling.desktop_stock]
    # Keep stock scheduling while isolating sched_ext warnings on enp13s0's IRQ thread.
    scx-loader.enable = false;

    # Qualcomm EDL mode access
    udev.extraRules = ''
      SUBSYSTEM=="usb", ATTRS{idVendor}=="05c6", ATTRS{idProduct}=="9008", MODE="0666"
      SUBSYSTEM=="block", ENV{ID_VENDOR_ID}=="1949", ENV{ID_MODEL_ID}=="0324", TAG+="uaccess"
      # Rockchip Maskrom/Loader
      SUBSYSTEM=="usb", ATTR{idVendor}=="2207", MODE="0660", GROUP="wheel"
      # SDWire (Realtek card reader with mux control)
      SUBSYSTEM=="usb", ATTR{idVendor}=="0bda", ATTR{idProduct}=="0316", MODE="0660", GROUP="wheel"
      # Elgato Stream Deck (OpenDeck)
      SUBSYSTEM=="usb", ATTRS{idVendor}=="0fd9", MODE="0660", TAG+="uaccess"
      KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="0fd9", MODE="0660", TAG+="uaccess"
    '';

    # r[impl onix.radicle_ci.seaglass_kiln]
    # r[impl onix.radicle_ci.seaglass_execute]
    traefik.dynamicConfigOptions.http = {
      routers.${kilnReportServerName} = {
        rule = kilnReportRouterRule;
        service = kilnReportServerName;
        entryPoints = [ "websecure" ];
        middlewares = [
          kilnReportTailnetMiddleware
          kilnReportStripPrefixMiddleware
          "security-headers"
        ];
        tls.certResolver = "letsencrypt";
      };
      services.${kilnReportServerName}.loadBalancer.servers = [
        { url = kilnReportBackendUrl; }
      ];
      middlewares = {
        ${kilnReportTailnetMiddleware}.ipAllowList.sourceRange = [ kilnReportTailnetSourceRange ];
        ${kilnReportStripPrefixMiddleware}.stripPrefix.prefixes = [ kilnReportUrlPrefix ];
      };
    };

    radicle.ci.broker = {
      enable = true;
      # The pinned broker already includes the namespace announcement fix.
      package = pkgs.radicle-ci-broker;
      settings = {
        max_run_time = kilnMaxRunTime;
        concurrent_adapters = kilnConcurrentAdapters;
        adapters.kiln = {
          command = "${
            inputs.kiln-ci-legacy.packages.${pkgs.stdenv.hostPlatform.system}.default
          }/bin/kiln-adapter-radicle";
          env = {
            KILN_ADAPTER_PROTOCOL = "defelo";
            KILN_REPORT_DIR = kilnReportDirectory;
            KILN_REPORT_BASE_URL = kilnReportBaseUrl;
            KILN_NIX = lib.getExe kilnNixCommand;
            KILN_MAX_OUTPUT_BYTES = toString kilnMaxOutputBytes;
            PATH = kilnExecutablePath;
          };
        };
        triggers = [
          {
            adapter = "kiln";
            filters = [
              {
                And = [
                  { Repository = privateSeaglassRid; }
                  { HasFile = "flake.nix"; }
                  "DefaultBranch"
                ];
              }
            ];
          }
        ];
      };
    };

    prometheus.ruleFiles = lib.mkIf config.services.prometheus.enable [
      (pkgs.writeText "fleet-resilience-alerts.yml" (
        builtins.toJSON {
          groups = [
            {
              name = "fleet_resilience_alerts";
              interval = "30s";
              rules = [
                {
                  alert = "SystemdUnitCrashLoop";
                  expr = ''(changes(systemd_unit_state{state=~"activating|failed",type="service"}[5m]) >= 4 and on (instance, name) systemd_unit_info{service_type!="oneshot"}) or changes(systemd_unit_state{state="failed",type="service"}[5m]) >= 2'';
                  for = "1m";
                  labels.severity = "critical";
                  annotations = {
                    summary = "Systemd unit crash-looping on {{ $labels.instance }}";
                    description = "Service {{ $labels.name }} activated or failed repeatedly within 5 minutes on {{ $labels.instance }}";
                  };
                }
                {
                  alert = "CoreFleetServiceInactive";
                  expr =
                    if config.onix.rex.legacyTailscaleServe.enable then
                      ''systemd_unit_state{name=~"kiln-fleet\\.service|kiln-web-service\\.service|molten\\.service|onix-mesh-continuity\\.service|rex-tailscale-serve\\.service",state="active"} != 1''
                    else
                      ''systemd_unit_state{name=~"kiln-fleet\\.service|kiln-web-service\\.service|molten\\.service|onix-mesh-continuity\\.service",state="active"} != 1'';
                  for = "2m";
                  labels.severity = "critical";
                  annotations = {
                    summary = "Core fleet service inactive on {{ $labels.instance }}";
                    description = "Critical service {{ $labels.name }} is not active on {{ $labels.instance }}";
                  };
                }
              ];
            }
          ];
        }
      ))
    ];
  };

  security = {
    pam.services = {
      sudo.fprintAuth = false;
    };

    # srvos sets security.sudo.execWheelOnly = true, which asserts that
    # extraRules only reference root/wheel. We need per-user rules here,
    # so disable it on this machine.
    sudo.execWheelOnly = lib.mkForce false;

    sudo.extraRules = [
      {
        users = [ ttWkv7OwnerControlUser ];
        commands = [
          {
            command = "${pkgs.bpftrace}/bin/bpftrace";
            options = [ "NOPASSWD" ];
          }
          {
            command = "/home/brittonr/.cargo-target/release/chaoscontrol-trace";
            options = [ "NOPASSWD" ];
          }
          {
            command = "/home/brittonr/.cargo-target/release/ebpf-trace-evidence-selftest";
            options = [ "NOPASSWD" ];
          }
        ]
        ++ ttWkv7OwnerControlSudoCommands;
      }
    ];
  };

  systemd = {
    services = {
      radicle-ci-broker.serviceConfig = {
        MemoryMax = kilnMemoryMax;
        CPUQuota = kilnCpuQuota;
      };

      ${kilnReportServerName} = {
        description = "Serve private Radicle CI reports through the local Traefik backend";
        after = [ "radicle-ci-broker.service" ];
        requires = [ "radicle-ci-broker.service" ];
        wantedBy = [ "multi-user.target" ];
        unitConfig.RequiresMountsFor = kilnReportDirectory;
        serviceConfig = {
          ExecStart = ''
            ${lib.getExe pkgs.static-web-server} \
              --host ${kilnReportServerBindAddress} \
              --port ${toString kilnReportServerPort} \
              --root ${kilnReportDirectory} \
              --log-level info \
              --directory-listing false \
              --disable-symlinks true \
              --ignore-hidden-files true
          '';
          User = kilnReportServerUser;
          Group = kilnReportServerGroup;
          WorkingDirectory = kilnReportDirectory;
          Restart = "on-failure";
          RestartSec = kilnReportServerRestartDelay;
          MemoryMax = kilnReportServerMemoryMax;
          CPUQuota = kilnReportServerCpuQuota;
          AmbientCapabilities = "";
          CapabilityBoundingSet = "";
          IPAddressAllow = [ "localhost" ];
          IPAddressDeny = [ "any" ];
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          NoNewPrivileges = true;
          PrivateDevices = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectSystem = "strict";
          ReadOnlyPaths = [ kilnReportDirectory ];
          RemoveIPC = true;
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_UNIX"
          ];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          UMask = "0077";
        };
      };

      ${seaglassReplicationServiceName} = {
        description = "Replicate private Seaglass source into managed Radicle storage";
        after = [
          "home-manager-${personalRadicleUserName}.service"
          "network-online.target"
          "radicle-node.service"
        ];
        wants = [
          "home-manager-${personalRadicleUserName}.service"
          "network-online.target"
        ];
        requires = [ "radicle-node.service" ];
        wantedBy = [ "multi-user.target" ];
        restartTriggers = [ seaglassReplicationCommand ];
        unitConfig.RequiresMountsFor = managedRadicleHome;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe seaglassReplicationCommand;
          RemainAfterExit = true;
          User = "root";
          Group = "root";
          WorkingDirectory = managedRadicleHome;
          BindReadOnlyPaths =
            config.systemd.services.radicle-policy-reconcile.serviceConfig.BindReadOnlyPaths;
          ReadWritePaths = [ managedRadicleHome ];
          AmbientCapabilities = [
            "CAP_DAC_OVERRIDE"
            "CAP_DAC_READ_SEARCH"
          ];
          CapabilityBoundingSet = [
            "CAP_DAC_OVERRIDE"
            "CAP_DAC_READ_SEARCH"
          ];
          InaccessiblePaths = [ "/run/secrets" ];
          LockPersonality = true;
          NoNewPrivileges = true;
          PrivateDevices = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = "read-only";
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectSystem = "strict";
          RemoveIPC = true;
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_UNIX"
          ];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SocketBindDeny = "any";
          SystemCallArchitectures = "native";
          UMask = "0077";
        };
      };

      # r[impl onix.tenstorrent.model_performance.managed_benchmark]
      ${ttBenchmarkServiceName} = {
        description = "Validated VibeThinker benchmark matrix for both P150 cards";
        serviceConfig = {
          Type = "oneshot";
          ExecCondition = "${pkgs.coreutils}/bin/test -f ${vibeThinkerModelPath}";
          ExecStart = lib.getExe ttBenchmarkOrchestrator;
          User = "root";
          Group = "root";
          StateDirectory = ttBenchmarkStateDirectory;
          StateDirectoryMode = ttBenchmarkStateDirectoryMode;
          CacheDirectory = ttBenchmarkCacheDirectory;
          LogsDirectory = ttBenchmarkLogsDirectory;
          WorkingDirectory = ttBenchmarkStateDir;
          TimeoutStartSec = "infinity";
        };
        environment = {
          HOME = ttBenchmarkStateDir;
          TT_METAL_HOME = ttMetaliumRuntimeRoot;
          TT_METAL_RUNTIME_ROOT = ttMetaliumRuntimeRoot;
          TT_MESH_GRAPH_DESC_PATH = ttP150x2MeshDescriptor;
        };
      };

      # r[impl onix.tenstorrent.concurrent_models.supra]
      # The 51M router is materially faster on CPU and leaves physical card 1
      # available for the larger vLLM service.
      llamacpp-server-supra-router = {
        description = "CPU inference server — Supra-Router-51M";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        preStart = ''
          mkdir -p ${supraModelsDir}
          if [ ! -f ${supraModelPath} ] && [ -f /home/brittonr/models/supra-router-51m.gguf ]; then
            cp /home/brittonr/models/supra-router-51m.gguf ${supraModelsDir}/
            chmod ${supraModelFileMode} ${supraModelPath}
          fi
        '';
        environment.HOME = supraStateDir;
        serviceConfig = {
          ExecStart = ''
            ${llamaCpuPkg}/bin/llama-server \
              --host 0.0.0.0 --port ${toString supraApiPort} \
              --model ${supraModelPath} \
              --alias Supra-Router-51M \
              --ctx-size ${toString supraContextSize} \
              --gpu-layers ${toString supraGpuLayerCount} \
              --load-mode none \
              --metrics \
              --threads ${toString supraWorkerThreads} \
              --threads-batch ${toString supraWorkerThreads} \
              --batch-size ${toString supraBatchSize} \
              --ubatch-size ${toString supraBatchSize} \
              --parallel ${toString supraParallelSlots} \
              --fit off \
              --temp 0.0
          '';
          Restart = "on-failure";
          RestartSec = supraRestartDelaySeconds;
          StateDirectory = supraStateDirectory;
          StateDirectoryMode = supraStateDirectoryMode;
          WorkingDirectory = supraStateDir;
          UnsetEnvironment = [
            "GGML_METALIUM_DEVICE_ID"
            "GGML_METALIUM_MESH_SHAPE"
            "GGML_METALIUM_TRACE"
            "TT_MESH_GRAPH_DESC_PATH"
            "TT_METAL_CACHE"
            "TT_METAL_INSPECTOR_RPC_SERVER_ADDRESS"
            "TT_METAL_LOGS_PATH"
            "TT_VISIBLE_DEVICES"
          ];
          User = "root";
          Group = "root";
        };
      };

      # Builds run in agents.slice below the control-plane services. Nix
      # builds are also capped by nix.settings max-jobs/cores above.
      nix-daemon.serviceConfig = {
        Slice = "agents.slice";
        CPUWeight = 25;
        IOWeight = 25;
        MemoryHigh = "16G";
      };

      # Kiln-dispatched agents run in this session's panes.
      herdr-kiln.serviceConfig.Slice = "agents.slice";

      # Control-plane units keep memory and CPU when agents and builds are busy.
      # Avoid restarting sshd or tailscaled mid-switch: systemd applies cgroup
      # properties on daemon-reload, and bouncing tailscaled drops 100.110.43.11
      # briefly and breaks tailnet-bound proxies during switch-to-configuration.
      sshd = {
        restartIfChanged = false;
        serviceConfig = {
          MemoryLow = "256M";
          CPUWeight = 200;
        };
      };
      tailscaled = {
        restartIfChanged = false;
        serviceConfig = {
          MemoryLow = "256M";
          CPUWeight = 200;
        };
      };
      underclass.serviceConfig = {
        MemoryLow = "1G";
        CPUWeight = 200;
      };
      kiln-fleet.serviceConfig = {
        MemoryLow = "1G";
        CPUWeight = 200;
      };

      # Bound crash-looping Tenstorrent model restarts and disable ~4.5 GiB
      # coredumps that saturate disk I/O and storage if the daemon crashes.
      ${qwenServiceName} = {
        startLimitIntervalSec = 300;
        startLimitBurst = 3;
        serviceConfig = {
          LimitCORE = "0";
          RestartSec = lib.mkForce "15s";
        };
      };
    };

    # Prevent suspend/sleep entirely — this machine should always stay on
    targets = {
      sleep.enable = false;
      suspend.enable = false;
      hibernate.enable = false;
      hybrid-sleep.enable = false;
    };
  };

  programs.fuse = {
    enable = true;
    userAllowOther = true;
  };

  # The hm-desktop Home Manager profile set (inventory/core/users.ncl) still
  # carries the GUI profiles. Their dconf settings need the dconf D-Bus service
  # and their xdg.portal config needs these links; the removed desktop and
  # xdg-portal tags used to provide both. No portal service or session runs.
  programs.dconf.enable = true;
  environment.pathsToLink = [
    "/share/applications"
    "/share/xdg-desktop-portal"
  ];

  environment.etc."tenstorrent/README.md".text = lib.mkAfter ''

    ### Declarative Qwen3.8-27B P150x2 service

    `${qwenUnitName}` is the only managed service that owns both P150 devices.
    It serves the pinned `${qwenModelRevision}` snapshot through the serialized
    OpenAI-compatible endpoint at
    `http://${qwenListenAddress}:${toString qwenApiPort}`. Prompt plus generation
    is limited to ${toString qwenMaximumSequenceLength} tokens. One request can
    generate at most ${toString qwenMaximumGenerationTokens} tokens. The
    imported `qwen38-tt-model-switch` fragment selects the eight-slot
    continuous scheduler, the hybrid prefix cache, traced prefill, and sampled
    fusion, and it grants the operator one passwordless rule for the
    `tt-model-owner` helper.

    The unit serves the receipt-bound package
    `/nix/store/aj5wfbg0slndcp7szj9h9jggqczli77c-qwen38-0.1.0` (execution
    identity `/nix/store/wlbzj42qsynbn2isa5xgf988yrad1nxd-qwen36-execution-identity-0.1.0`),
    evaluated with the pinned `nixpkgs-qwen38-admitted` revision so the
    derivation matches the admitted build. Do not swap in a rebuild under the
    host nixpkgs: the receipt guard refuses it.

    The generated configuration enables the unit, so the next rebuild that
    activates this generation starts it at boot and removes the stale mask.
    Nothing changes on the running host until then. After that activation,
    receipt-bound package moves use the operator profile service without sudo:
    the unit stays enabled and only the operator-owned `current` symlink moves.
    To keep it down after such a rebuild, roll back with
    `nixos-rebuild switch --rollback`, or mask it with
    `systemctl mask ${qwenUnitName}`.

    The retired `${vibeThinkerUnitName}` and `${p150LlamaUnitName}` units are
    absent from the generated host configuration. The Qwen unit also declares
    both names as conflicts to stop stale units during activation.

    Verify the deployed service with:

    ```sh
    systemctl status ${qwenUnitName}
    curl --fail http://${qwenListenAddress}:${toString qwenApiPort}/healthz
    ```

    ### britton-desktop ttWKV7 owner control

    The host installs `${ttWkv7OwnerControlCommandName}` as a least-privilege
    interface for the Qwen owner lifecycle:

    ```sh
    ${ttWkv7OwnerControlCommandName} validate
    ${ttWkv7OwnerControlCommandName} isolate
    ${ttWkv7OwnerControlCommandName} restore
    ```

    `validate` performs no service mutation. `isolate` and `restore` affect only
    `${qwenUnitName}`. Ownership inspection is fixed to
    `${ttWkv7DiagnosticDevicePath}`. This capability does not authorize a
    hardware probe, select a device, create runtime state, or permit a retry.
  '';

  environment.systemPackages = with pkgs; [
    bpftrace
    branchfs
    # Required by mantle's FUSE sandboxes (`fusermount3`) and branchfs on a
    # headless server once the `desktop` tag is removed.
    fuse3
    imagemagick
    llamaCpuPkg
    ttBenchmarkCommand
    ttWkv7OwnerControl
    # r[verify onix.tenstorrent.native_runtime.rwkv7_p150x2.production_observation]
    rwkv7P150x2Runtime
    rwkv7P150x2Evidence
    self.packages.${pkgs.stdenv.hostPlatform.system}.ttsim
    # Keep the wrapped Herdr base on the accepted llm-agents provider.
    # r[impl onix.britton-desktop.herdr.wrapper.install]
    # r[impl onix.britton-desktop.herdr.wrapper.install.provider]
    herdr
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-deploy
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-worktree-gc
  ];

  # ZFS on the 4TB data drive
  networking.hostId = "07e6df3e";
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.extraPools = [ "datapool" ];

  # Ensure zfs_bclone_enabled=0 applies immediately on switch (in addition to
  # boot.kernelParams) so the running kernel is protected without a reboot.
  systemd.tmpfiles.rules = [
    "w /sys/module/zfs/parameters/zfs_bclone_enabled - - - - 0"
  ];

  # Keep Wake-on-LAN magic packets declaratively enabled on the wired NIC.
  networking.interfaces.enp13s0.wakeOnLan.enable = true;

  # Put /tmp on the 4TB datapool instead of RAM-backed tmpfs, while keeping
  # classic scratch-directory semantics across boots.
  boot.tmp = {
    useTmpfs = false;
    cleanOnBoot = true;
  };
}
