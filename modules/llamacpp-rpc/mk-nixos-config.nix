# Reusable NixOS builder for llama.cpp RPC workers and elastic cluster-spillover
# servers over the paired Strix Halo 65k-MTU Thunderbolt/RDMA interconnect.
#
# Pure Nix + Nushell (zero .sh or .py files).
{
  config,
  lib,
  pkgs,
  role,
  settings ? { },
}:
let
  clusterNet = config.onix.vllmClusterNetwork or { };
  hasClusterNet = clusterNet != { } && (clusterNet ? localAddress);
  pkg = pkgs.llamacpp-rocm-rpc;

  # Worker settings
  workerBindAddress =
    let
      configured = settings.bindAddress or null;
    in
    if configured != null && configured != "" then
      configured
    else if hasClusterNet then
      clusterNet.localAddress
    else
      "127.0.0.1";
  workerBindInterface =
    let
      configured = settings.bindInterface or null;
    in
    if configured != null && configured != "" then
      configured
    else if hasClusterNet then
      clusterNet.interface
    else
      null;
  workerPort = settings.port or (clusterNet.rpcPort or 50052);
  workerEnableCache = settings.enableCache or true;
  workerMemoryBudgetGiB = settings.memoryBudgetGiB or (clusterNet.localVramGiB or 48);
  workerOpenGlobalFirewall = settings.openGlobalFirewall or false;
  workerAutoStart = settings.autoStart or true;

  # Server (elastic cluster spillover head) settings
  serverHost = settings.host or "127.0.0.1";
  serverPort = settings.port or 13307;
  serverModel = settings.model or null;
  serverModelPathOverride = settings.modelPath or null;
  serverRpcWorkers =
    let
      configured = settings.rpcWorkers or [ ];
    in
    if configured != [ ] then
      configured
    else if hasClusterNet then
      clusterNet.rpcWorkerEndpoints or [ ]
    else
      [ ];
  serverGpuLayers = settings.gpuLayers or 999;
  serverFlashAttention = settings.flashAttention or true;
  serverContextSize = settings.contextSize or 32768;
  serverNoMmap = settings.noMmap or true;
  serverCacheTypeK = settings.cacheTypeK or "q8_0";
  serverCacheTypeV = settings.cacheTypeV or "q8_0";
  serverExtraArgs = settings.extraArgs or [ ];
  serverAutoStart = settings.autoStart or false;
  serverConflictingUnits = settings.conflictingUnits or [ ];
  serverServiceName = settings.serviceName or "llamacpp-rpc-cluster";
  serverStateDir = "/var/lib/${serverServiceName}";
  serverModelsDir = "${serverStateDir}/models";
  serverModelPath =
    if serverModelPathOverride != null then
      serverModelPathOverride
    else if serverModel != null then
      "${serverModelsDir}/${serverModel.file}"
    else
      "${serverModelsDir}/active-model.gguf";
  serverOpenFirewall = settings.openFirewall or false;

  waitFastLinkScript = pkgs.writeScript "llamacpp-rpc-wait-fastlink.nu" ''
    #!${lib.getExe pkgs.nushell}
    let target_ip = ${builtins.toJSON workerBindAddress}
    let iface = ${builtins.toJSON (if workerBindInterface == null then "" else workerBindInterface)}
    if $target_ip == "0.0.0.0" or $target_ip == "127.0.0.1" {
      exit 0
    }
    for _ in 1..30 {
      let args = if ($iface | is-not-empty) {
        ["-json", "-4", "addr", "show", "dev", $iface]
      } else {
        ["-json", "-4", "addr", "show"]
      }
      let res = (do -i { ^${pkgs.iproute2}/bin/ip ...$args } | complete)
      if $res.exit_code == 0 {
        let parsed = (try { $res.stdout | from json } catch { [] })
        let matched = (
          $parsed
          | each {|dev| $dev.addr_info? | default [] }
          | flatten
          | any {|a| ($a.local? | default "") == $target_ip }
        )
        if $matched {
          exit 0
        }
      }
      sleep 1sec
    }
    error make { msg: $"llamacpp-rpc-worker: timed out waiting for fast-link IP ($target_ip) on interface ($iface)" }
  '';

  clusterCtl = pkgs.writeScriptBin "llamacpp-cluster-ctl" ''
    #!${lib.getExe pkgs.nushell}
    # Elastic 144 GiB Strix Halo llama.cpp RPC cluster bridge controller.
    # Inspects fast-link topology, probes RPC workers, and manages spillover unit lifecycle.

    let topology = ${builtins.toJSON {
      host = config.networking.hostName;
      role = role;
      backend = clusterNet.backend or "standalone";
      interface = clusterNet.interface or "none";
      mtu_bytes = clusterNet.mtuBytes or 1500;
      local_address = clusterNet.localAddress or workerBindAddress;
      head_address = clusterNet.headAddress or "";
      rpc_port = workerPort;
      rpc_workers = serverRpcWorkers;
      local_vram_gib = clusterNet.localVramGiB or workerMemoryBudgetGiB;
      combined_vram_gib = clusterNet.combinedVramGiB or workerMemoryBudgetGiB;
      spillover_service = serverServiceName;
      spillover_port = serverPort;
      spillover_model_symlink = serverModelPath;
    }}

    def "main status" [] {
      let unit = if $topology.role == "worker" { "llamacpp-rpc-worker.service" } else { $"($topology.spillover_service).service" }
      let state = (do -i { ^${pkgs.systemd}/bin/systemctl is-active $unit } | complete | get stdout | str trim)
      $topology | merge {
        unit: $unit,
        unit_state: $state,
        active_model_present: ($topology.spillover_model_symlink | path exists),
      } | to json --indent 2
    }

    def "main probe-rpc" [] {
      let workers = if $topology.role == "worker" {
        [$"($topology.local_address):($topology.rpc_port)"]
      } else {
        $topology.rpc_workers
      }
      let checks = ($workers | each {|endpoint|
        let parts = ($endpoint | split row ":")
        let ip = ($parts | get 0)
        let port = ($parts | get 1)
        let res = (do -i { ^${pkgs.iputils}/bin/ping -c 1 -W 2 $ip } | complete)
        {
          endpoint: $endpoint,
          host_reachable: ($res.exit_code == 0),
          port: ($port | into int),
        }
      })
      {
        backend: $topology.backend,
        interface: $topology.interface,
        mtu_bytes: $topology.mtu_bytes,
        combined_vram_gib: $topology.combined_vram_gib,
        workers: $checks,
      } | to json --indent 2
    }

    def "main activate" [model_path: path] {
      if $topology.role != "server" {
        error make { msg: "llamacpp-cluster-ctl activate is only valid on the cluster head (aspen1)" }
      }
      let expanded_model = ($model_path | path expand)
      if not ($expanded_model | path exists) {
        error make { msg: $"model GGUF not found: ($expanded_model)" }
      }
      mkdir ($topology.spillover_model_symlink | path dirname)
      ^${pkgs.coreutils}/bin/ln -sfn $expanded_model $topology.spillover_model_symlink
      ^${pkgs.systemd}/bin/systemctl start $"($topology.spillover_service).service"
      main status
    }

    def "main deactivate" [] {
      if $topology.role != "server" {
        error make { msg: "llamacpp-cluster-ctl deactivate is only valid on the cluster head (aspen1)" }
      }
      ^${pkgs.systemd}/bin/systemctl stop $"($topology.spillover_service).service"
      main status
    }

    def main [] {
      main status
    }
  '';

  workerConfig = {
    assertions = [
      {
        assertion = workerBindAddress != "";
        message = "llamacpp-rpc worker: bindAddress must not be empty";
      }
      {
        assertion = workerPort > 0 && workerPort < 65536;
        message = "llamacpp-rpc worker: port must be a valid TCP port";
      }
    ];

    environment.systemPackages = [
      pkg
      clusterCtl
    ];

    systemd.services.llamacpp-rpc-worker = {
      description = "llama.cpp RPC GPU worker over fast-link (${workerBindAddress}:${toString workerPort}, ${toString workerMemoryBudgetGiB} GiB GTT)";
      after = [
        "network-online.target"
        "systemd-networkd.service"
      ];
      wants = [
        "network-online.target"
        "systemd-networkd.service"
      ];
      wantedBy = lib.mkIf workerAutoStart [ "multi-user.target" ];

      serviceConfig = {
        ExecStartPre = "${waitFastLinkScript}";
        ExecStart = lib.escapeShellArgs (
          [
            "${pkg}/bin/ggml-rpc-server"
            "--host"
            workerBindAddress
            "--port"
            (toString workerPort)
          ]
          ++ lib.optionals workerEnableCache [ "-c" ]
        );
        Restart = "on-failure";
        RestartSec = 5;
        # Root is required for /dev/kfd + /dev/dri ROCm device access.
        User = "root";
        Group = "root";
        StateDirectory = "llamacpp-rpc-worker";
        StateDirectoryMode = "0750";
      };

      environment = {
        HOME = "/var/lib/llamacpp-rpc-worker";
        HSA_OVERRIDE_GFX_VERSION = "11.5.1";
        HSA_ENABLE_SDMA = "0";
        GGML_RPC_MEM_BUDGET_GIB = toString workerMemoryBudgetGiB;
      };
    };

    # Scope RPC firewall opening strictly to the private fast-link interface
    # (br-tbt / rdma0) unless global firewall opening is explicitly requested.
    networking.firewall = lib.mkMerge [
      (lib.mkIf (workerBindInterface != null && !workerOpenGlobalFirewall) {
        interfaces.${workerBindInterface}.allowedTCPPorts = [ workerPort ];
      })
      (lib.mkIf workerOpenGlobalFirewall {
        allowedTCPPorts = [ workerPort ];
      })
    ];
  };

  serverArgs = [
    "${pkg}/bin/llama-server"
    "--host"
    serverHost
    "--port"
    (toString serverPort)
    "-m"
    serverModelPath
    "-ngl"
    (toString serverGpuLayers)
    "-c"
    (toString serverContextSize)
    "--metrics"
    "--no-ui"
  ]
  ++ lib.optionals (serverRpcWorkers != [ ]) [
    "--rpc"
    (lib.concatStringsSep "," serverRpcWorkers)
  ]
  ++ lib.optionals serverFlashAttention [
    "-fa"
    "on"
  ]
  ++ lib.optionals serverNoMmap [ "--no-mmap" ]
  ++ lib.optionals (serverCacheTypeK != null) [
    "--cache-type-k"
    serverCacheTypeK
  ]
  ++ lib.optionals (serverCacheTypeV != null) [
    "--cache-type-v"
    serverCacheTypeV
  ]
  ++ serverExtraArgs;

  serverPullScript = pkgs.writeScript "llamacpp-rpc-model-pull.nu" ''
    #!${lib.getExe pkgs.nushell}
    let model_dir = ${builtins.toJSON serverModelsDir}
    let model_file = ${builtins.toJSON (if serverModel != null then serverModel.file else "")}
    let model_repo = ${builtins.toJSON (if serverModel != null then serverModel.repo else "")}
    let model_path = $"($model_dir)/($model_file)"
    let partial_path = $"($model_path).partial"
    let model_url = $"https://huggingface.co/($model_repo)/resolve/main/($model_file)"

    mkdir $model_dir
    if ($model_path | path exists) {
      print $"Model already present: ($model_file)"
      exit 0
    }
    print $"Downloading model: ($model_repo)/($model_file)"
    ^${pkgs.curl}/bin/curl --fail --location --retry 5 --retry-delay 10 --continue-at - --output $partial_path $model_url
    mv $partial_path $model_path
    print $"Download complete: ($model_file)"
  '';

  serverConfig = {
    assertions = [
      {
        assertion = serverHost != "";
        message = "llamacpp-rpc server (${serverServiceName}): host must not be empty";
      }
      {
        assertion = serverPort > 0 && serverPort < 65536;
        message = "llamacpp-rpc server (${serverServiceName}): port must be a valid TCP port";
      }
      {
        assertion = serverContextSize > 0;
        message = "llamacpp-rpc server (${serverServiceName}): contextSize must be positive";
      }
    ];

    environment.systemPackages = [
      pkg
      clusterCtl
    ];

    systemd = {
      tmpfiles.rules = [
        "d ${serverModelsDir} 0755 root root -"
      ];

      services = {
        "${serverServiceName}-model-pull" = lib.mkIf (serverModel != null) {
          description = "Download llama.cpp GGUF model for ${serverServiceName}";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          wantedBy = lib.mkIf serverAutoStart [ "multi-user.target" ];
          before = [ "${serverServiceName}.service" ];

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = "60s";
            TimeoutStartSec = "infinity";
            ExecStart = "${serverPullScript}";
          };

          environment.HOME = serverStateDir;
        };

        ${serverServiceName} = {
          description = "llama.cpp elastic RPC cluster spillover server (${serverHost}:${toString serverPort}, ${toString (clusterNet.combinedVramGiB or 144)} GiB combined VRAM)";
          after = [
            "network-online.target"
            "systemd-networkd.service"
          ]
          ++ lib.optionals (serverModel != null) [ "${serverServiceName}-model-pull.service" ];
          wants = [
            "network-online.target"
            "systemd-networkd.service"
          ];
          requires = lib.optionals (serverModel != null) [ "${serverServiceName}-model-pull.service" ];
          conflicts = serverConflictingUnits;
          wantedBy = lib.mkIf serverAutoStart [ "multi-user.target" ];

          unitConfig = {
            ConditionPathExists = serverModelPath;
          };

          serviceConfig = {
            ExecStart = lib.escapeShellArgs serverArgs;
            Restart = "on-failure";
            RestartSec = 10;
            User = "root";
            Group = "root";
            StateDirectory = serverServiceName;
            StateDirectoryMode = "0755";
          };

          environment = {
            HOME = serverStateDir;
            HSA_OVERRIDE_GFX_VERSION = "11.5.1";
            HSA_ENABLE_SDMA = "0";
            VLLM_CLUSTER_COMBINED_VRAM_GIB = toString (clusterNet.combinedVramGiB or 144);
          };
        };
      };
    };

    networking.firewall.allowedTCPPorts = lib.mkIf serverOpenFirewall [ serverPort ];
  };
in
if role == "worker" then
  workerConfig
else if role == "server" then
  serverConfig
else
  throw "modules/llamacpp-rpc/mk-nixos-config.nix: unsupported role '${role}' (expected 'worker' or 'server')"
