{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  amdNpuKernelModule = "amdxdna";
  amdNpuUser = "brittonr";
  amdNpuMemlockBytes = 256 * 1024 * 1024;
  ondemandServiceName = "aspen2-ondemand-llm";
  ondemandStateDir = "/var/lib/${ondemandServiceName}";
  ondemandModelsDir = "${ondemandStateDir}/models";
  ondemandActiveModel = "${ondemandModelsDir}/active-model.gguf";
  ondemandPort = 13305;
  ondemandIdleEvictSeconds = 600;
  ondemandGpuBudgetGiB = 48;

  # Pure Nushell dynamic on-demand model residency controller for aspen2's
  # unlocked 48 GiB Radeon 8060S GPU. Coordinates cleanly with
  # llamacpp-rpc-worker.service (which pools aspen2's 48 GiB with aspen1's
  # 96 GiB into a 144 GiB cluster over the 65k-MTU Thunderbolt/RDMA link).
  aspen2ResidencyCtl = pkgs.writeScriptBin "aspen2-residency-ctl" ''
    #!${lib.getExe pkgs.nushell}
    let service = "${ondemandServiceName}.service"
    let rpc_service = "llamacpp-rpc-worker.service"
    let models_dir = "${ondemandModelsDir}"
    let active_link = "${ondemandActiveModel}"
    let runtime_dir = "/run/${ondemandServiceName}"
    let activity_file = $"($runtime_dir)/activity.json"
    let idle_evict_sec = ${toString ondemandIdleEvictSeconds}

    def "main status" [] {
      let llm_state = (do -i { ^${pkgs.systemd}/bin/systemctl is-active $service } | complete | get stdout | str trim)
      let rpc_state = (do -i { ^${pkgs.systemd}/bin/systemctl is-active $rpc_service } | complete | get stdout | str trim)
      let staged = if ($models_dir | path exists) {
        (ls $models_dir | where type == "file" and ($it.name | str ends-with ".gguf") | get name)
      } else {
        []
      }
      {
        host: "aspen2",
        gpu_budget_gib: ${toString ondemandGpuBudgetGiB},
        idle_eviction_seconds: $idle_evict_sec,
        ondemand_service: $service,
        ondemand_state: $llm_state,
        rpc_worker_service: $rpc_service,
        rpc_worker_state: $rpc_state,
        active_model_present: ($active_link | path exists),
        staged_models: $staged,
      } | to json --indent 2
    }

    def "main activate" [model_path: path] {
      let expanded_model = ($model_path | path expand)
      if not ($expanded_model | path exists) {
        error make { msg: $"aspen2-residency-ctl: model not found: ($expanded_model)" }
      }
      mkdir $models_dir
      ^${pkgs.coreutils}/bin/ln -sfn $expanded_model $active_link
      ^${pkgs.systemd}/bin/systemctl start $service
      main status
    }

    def "main evict" [] {
      ^${pkgs.systemd}/bin/systemctl stop $service
      main status
    }

    def "main reap" [] {
      let state = (do -i { ^${pkgs.systemd}/bin/systemctl is-active $service } | complete | get stdout | str trim)
      if $state != "active" {
        exit 0
      }
      mkdir $runtime_dir
      let now = ((date now | format date "%s") | into int)
      let metrics_res = (do -i { ^${pkgs.curl}/bin/curl -fsS -m 3 http://127.0.0.1:${toString ondemandPort}/metrics } | complete)
      if $metrics_res.exit_code != 0 {
        exit 0
      }
      let token_vals = (
        $metrics_res.stdout
        | lines
        | where {|l| ($l | str starts-with "llamacpp:tokens_predicted_total ") or ($l | str starts-with "llamacpp:prompt_tokens_total ") }
        | each {|l| ($l | split row " " | last | into float) }
      )
      let tokens_total = if ($token_vals | is-empty) { 0.0 } else { $token_vals | math sum }
      let prev = if ($activity_file | path exists) {
        try { open $activity_file } catch { { last_active: $now, tokens: $tokens_total } }
      } else {
        { last_active: $now, tokens: $tokens_total }
      }
      let last_active = if $tokens_total != ($prev.tokens? | default (-1.0)) {
        $now
      } else {
        ($prev.last_active? | default $now)
      }
      let idle_for = ($now - $last_active)
      if $idle_for >= $idle_evict_sec {
        ^${pkgs.systemd}/bin/systemctl stop $service
        { evicted: true, idle_seconds: $idle_for } | to json --indent 2
      } else {
        { last_active: $last_active, tokens: $tokens_total } | to json --indent 2 | save -f $activity_file
        { evicted: false, idle_seconds: $idle_for } | to json --indent 2
      }
    }

    def main [] {
      main status
    }
  '';
in
{
  imports = [
    ../../inventory/tags/common/herdr-iroh.nix
    ../../modules/kiln-fleet/agent-host.nix
    ../../modules/kiln-fleet/cluster.nix
    inputs.molten.nixosModules.molten
    ../../modules/molten-node/default.nix
    inputs.nixos-hardware.nixosModules.framework-desktop-amd-ai-max-300-series
    # Expose aspen2's 48 GiB Radeon 8060S GTT to aspen1 over the 65k-MTU
    # Thunderbolt/RDMA fast-link (10.10.10.2:50052) for 144 GiB combined VRAM.
    (
      {
        config,
        lib,
        pkgs,
        ...
      }:
      import ../../modules/llamacpp-rpc/mk-nixos-config.nix {
        inherit config lib pkgs;
        role = "worker";
        settings = {
          port = 50052;
          enableCache = true;
          memoryBudgetGiB = ondemandGpuBudgetGiB;
          openGlobalFirewall = false;
          autoStart = true;
        };
      }
    )
  ];

  # 3-node Molten Raft HA standby voter #3 (direct LAN :9420 Raft, :9421 Iroh
  # RPC, loopback :8096 API to avoid music-assistant:8095). Replaces portable
  # laptop aspen3 so Raft quorum lives strictly on always-on hosts.
  onix.kilnFleet.cluster.enable = true;

  # Provision the shared kiln-fleet cluster key via sops-nix on the OnixOS
  # cutover build (where Clan's vars backend is absent). vars/shared/kiln-fleet-cluster-key
  # is encrypted to aspen2's age key and verified by onixos/nix/encrypted-secrets.nix.
  sops.secrets."kiln-fleet-cluster-key/cluster.key" = lib.mkIf (!(config.clan.core.vars ? settings)) {
    sopsFile = ../../vars/shared/kiln-fleet-cluster-key/cluster.key/secret;
    format = "binary";
    owner = "kiln-fleet";
    group = "kiln-fleet";
    mode = "0400";
    restartUnits = [ "kiln-fleet.service" ];
  };

  networking = {
    hostName = "aspen2";
  };

  time.timeZone = "America/New_York";

  # LLM-optimized: TTM pages_limit set in gpu-unified-memory tag (48 GiB GTT-backed).
  # Keep BIOS VRAM carve-out small (0.5GB); unified memory has no perf penalty.
  # Load amdxdna so the Strix Halo Ryzen AI XDNA 2 NPU joins the Liquid Compute fabric as /dev/accel/accel*.
  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    kernelModules = [ amdNpuKernelModule ];
  };

  # udev rules for ROCm GPU and XDNA 2 NPU access (matching aspen3).
  services.udev.extraRules = ''
    # KFD (Kernel Fusion Driver) for ROCm compute
    SUBSYSTEM=="kfd", GROUP="render", MODE="0666"
    # DRM devices for GPU access
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", GROUP="render", MODE="0666"
    SUBSYSTEM=="drm", KERNEL=="renderD[0-9]*", GROUP="render", MODE="0666"
    # AMD XDNA 2 NPU accelerator device
    SUBSYSTEM=="accel", KERNEL=="accel[0-9]*", GROUP="render", MODE="0666"
  '';

  # XDNA maps a locked heap; PAM's memlock unit is KiB.
  security.pam.loginLimits = [
    {
      domain = amdNpuUser;
      type = "-";
      item = "memlock";
      value = toString (amdNpuMemlockBytes / 1024);
    }
    {
      domain = "@render";
      type = "-";
      item = "memlock";
      value = toString (amdNpuMemlockBytes / 1024);
    }
  ];

  users.users.${amdNpuUser}.extraGroups = [
    "render"
    "video"
  ];

  systemd = {
    tmpfiles.rules = [
      "d ${ondemandModelsDir} 0755 root root -"
    ];

    services = {
      "user@${toString config.users.users.${amdNpuUser}.uid}" = {
        overrideStrategy = "asDropin";
        restartIfChanged = false;
        serviceConfig.LimitMEMLOCK = toString amdNpuMemlockBytes;
      };

      # Unlock aspen2's 48 GiB Radeon 8060S GPU for local dynamic on-demand
      # OpenAI-compatible inference (advertised via mesh-llm extra_endpoints).
      ${ondemandServiceName} = {
        description = "Aspen2 on-demand Radeon 8060S ROCm OpenAI inference server (48 GiB GTT)";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        unitConfig.ConditionPathExists = ondemandActiveModel;
        environment = {
          HOME = ondemandStateDir;
          HSA_OVERRIDE_GFX_VERSION = "11.5.1";
          HSA_ENABLE_SDMA = "0";
          ASPEN2_GPU_BUDGET_GIB = toString ondemandGpuBudgetGiB;
          ASPEN2_IDLE_EVICT_SECONDS = toString ondemandIdleEvictSeconds;
        };
        serviceConfig = {
          Type = "simple";
          User = "root";
          Group = "root";
          StateDirectory = ondemandServiceName;
          StateDirectoryMode = "0755";
          ExecStart = lib.escapeShellArgs [
            "${pkgs.llamacpp-rocm-rpc}/bin/llama-server"
            "--host"
            "127.0.0.1"
            "--port"
            (toString ondemandPort)
            "-m"
            ondemandActiveModel
            "-ngl"
            "999"
            "-c"
            "32768"
            "-fa"
            "on"
            "--cache-type-k"
            "q8_0"
            "--cache-type-v"
            "q8_0"
            "--no-mmap"
            "--metrics"
            "--no-ui"
          ];
          Restart = "on-failure";
          RestartSec = 10;
        };
      };

      "${ondemandServiceName}-reaper" = {
        description = "Evict idle Aspen2 on-demand model to free 48 GiB Radeon 8060S GTT for cluster spillover";
        serviceConfig = {
          Type = "oneshot";
          RuntimeDirectory = ondemandServiceName;
          RuntimeDirectoryPreserve = "yes";
          ExecStart = "${lib.getExe aspen2ResidencyCtl} reap";
        };
      };
    };

    timers."${ondemandServiceName}-reaper" = {
      description = "Periodically check Aspen2 on-demand LLM idle residency timeout";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "3min";
        OnUnitActiveSec = "2min";
        AccuracySec = "15s";
      };
    };
  };

  # Install terraform/tofu for Keycloak terraform integration, XDNA 2 NPU runtime, and residency CLI
  environment.systemPackages = with pkgs; [
    amd-xdna-runtime
    aspen2ResidencyCtl
    opentofu # OpenTofu (Terraform fork)
    # r[impl onix.herdr.fleet.aspen2]
    herdr
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-deploy
    inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.onix-worktree-gc
  ];

  services = {
    # Music Assistant - Music library and streaming service
    music-assistant = {
      enable = true;
    };
  };
}
