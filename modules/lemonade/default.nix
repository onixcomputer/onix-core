# Lemonade — OpenAI-compatible local LLM server.
#
# Runs lemond as a systemd service, configured to use the nixpkgs-built
# llamacpp-rocm-rpc binary for ROCm inference instead of downloading
# upstream binaries (which are dynamically linked against Ubuntu's glibc
# and won't run on NixOS).
{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };
in
{
  _class = "clan.service";

  manifest = {
    name = "lemonade";
    readme = "Lemonade local LLM inference server with OpenAI-compatible API";
    description = "OpenAI-compatible local LLM, image, and speech server optimized for AMD GPUs";
    categories = [
      "AI/ML"
      "Inference"
    ];
  };

  roles = {
    default = {
      description = "Lemonade server providing OpenAI-compatible LLM endpoints";
      interface = mkSettings.mkInterface schema.default;

      perInstance =
        { extendSettings, ... }:
        {
          nixosModule =
            {
              config,
              pkgs,
              lib,
              ...
            }:
            let
              ms = import ../../lib/mk-settings.nix { inherit lib; };
              cfg = extendSettings (ms.mkDefaults schema.default);

              inherit (cfg)
                host
                port
                backend
                models
                customModels
                contextSize
                maxLoadedModels
                globalTimeout
                extraArgs
                clusterRpcClient
                clusterRpcWorker
                clusterRpcPort
                clusterRpcBindHost
                clusterRpcWorkers
                clusterRpcCache
                clusterRpcDevice
                clusterRpcExtraArgs
                offline
                healthCheckInterval
                healthCheckThreshold
                healthCheckGrace
                ;

              healthEnabled = healthCheckInterval > 0;

              lemonadePkg = pkgs.lemonade-server;
              llamacppPkg = pkgs.llamacpp-rocm-rpc;

              stateDir = "/var/lib/lemonade";
              localConnectHost =
                if host == "0.0.0.0" then
                  "127.0.0.1"
                else if host == "::" then
                  "::1"
                else
                  host;
              localConnectUrlHost =
                if lib.hasInfix ":" localConnectHost then "[${localConnectHost}]" else localConnectHost;

              clusterNetwork = config.onix.vllmClusterNetwork or { };
              clusterLocalAddress = clusterNetwork.localAddress or null;
              clusterWorkerAddresses = clusterNetwork.workerAddresses or [ ];
              derivedRpcWorkers = map (address: "${address}:${toString clusterRpcPort}") clusterWorkerAddresses;
              rpcWorkerEndpoints = if clusterRpcWorkers != [ ] then clusterRpcWorkers else derivedRpcWorkers;
              rpcEndpoints = lib.concatStringsSep "," rpcWorkerEndpoints;
              hasManualRpcArg = lib.hasInfix "--rpc" extraArgs;
              clusterRpcBindAddress =
                if clusterRpcBindHost != null then clusterRpcBindHost else clusterLocalAddress;
              safeClusterRpcBindAddress =
                if clusterRpcBindAddress != null then clusterRpcBindAddress else "127.0.0.1";
              clusterRpcClientArgs = lib.optionalString clusterRpcClient "--rpc ${rpcEndpoints}";
              effectiveExtraArgs = lib.concatStringsSep " " (
                lib.filter (value: value != "") [
                  extraArgs
                  clusterRpcClientArgs
                ]
              );
              rpcWorkerArgs = [
                "${llamacppPkg}/bin/ggml-rpc-server"
                "-H"
                safeClusterRpcBindAddress
                "-p"
                (toString clusterRpcPort)
              ]
              ++ lib.optionals clusterRpcCache [ "--cache" ]
              ++ lib.optionals (clusterRpcDevice != null && clusterRpcDevice != "") [
                "--device"
                clusterRpcDevice
              ];
              rpcWorkerCommand =
                lib.escapeShellArgs rpcWorkerArgs
                + lib.optionalString (clusterRpcExtraArgs != "") " ${clusterRpcExtraArgs}";

              # Config JSON written to the cache dir at service start.
              # Overrides defaults.json with NixOS-managed values.
              configJson = pkgs.writeText "lemonade-config.json" (
                builtins.toJSON {
                  config_version = 1;
                  inherit host port;
                  ctx_size = contextSize;
                  max_loaded_models = maxLoadedModels;
                  global_timeout = globalTimeout;
                  inherit offline;
                  llamacpp = {
                    backend = if backend == "system" then "auto" else backend;
                    prefer_system = backend == "system";
                    # Point at nix-built llama-server to avoid runtime downloads
                    # of dynamically-linked upstream binaries.
                    rocm_bin = "${llamacppPkg}/bin/llama-server";
                    vulkan_bin = "builtin";
                    cpu_bin = "builtin";
                  }
                  // {
                    args = "--metrics" + lib.optionalString (effectiveExtraArgs != "") " ${effectiveExtraArgs}";
                  };
                }
              );

              # user_models.json — registers custom HuggingFace models so
              # lemonade can pull and serve them. Keys are model names (without
              # the "user." prefix that lemonade adds automatically).
              userModelsJson = pkgs.writeText "lemonade-user-models.json" (
                builtins.toJSON (
                  builtins.mapAttrs (
                    _: m:
                    {
                      inherit (m) checkpoint;
                      recipe = m.recipe or "llamacpp";
                    }
                    // lib.optionalAttrs (m ? size) { inherit (m) size; }
                    // lib.optionalAttrs (m ? mmproj) { inherit (m) mmproj; }
                    // lib.optionalAttrs (m ? labels) { inherit (m) labels; }
                  ) customModels
                )
              );

              # recipe_options.json — per-model runtime settings (context size,
              # backend). Uses "user.<name>" keys matching lemonade's prefix.
              recipeOptionsJson = pkgs.writeText "lemonade-recipe-options.json" (
                builtins.toJSON (
                  builtins.mapAttrs (
                    _name: _:
                    {
                      ctx_size = contextSize;
                      llamacpp_backend = if backend == "system" then "vulkan" else backend;
                    }
                    // lib.optionalAttrs (effectiveExtraArgs != "") {
                      llamacpp_args = effectiveExtraArgs;
                    }
                  ) (lib.mapAttrs' (name: value: lib.nameValuePair "user.${name}" value) customModels)
                )
              );

              pullScript = pkgs.writeShellApplication {
                name = "lemonade-model-pull";
                excludeShellChecks = [
                  "SC2043" # "loop will only run once" — valid for single-model lists
                ];
                runtimeInputs = [
                  lemonadePkg
                  pkgs.curl
                ];
                text = ''
                  ready=false
                  for i in $(seq 1 30); do
                    if curl -sf "http://${localConnectUrlHost}:${toString port}/live" >/dev/null 2>&1; then
                      ready=true
                      break
                    fi
                    echo "Waiting for Lemonade to be ready... ($i/30)"
                    sleep 2
                  done

                  if [ "$ready" = "false" ]; then
                    echo "ERROR: Lemonade not ready after 60s"
                    exit 1
                  fi

                  for model in ${lib.concatStringsSep " " (map lib.escapeShellArg models)}; do
                    echo "Pulling model: $model"
                    lemonade --host ${lib.escapeShellArg localConnectHost} --port ${toString port} pull "$model" || {
                      echo "WARNING: Failed to pull $model, will retry on next activation"
                    }
                  done
                '';
              };
              rpcWorker = pkgs.writeShellApplication {
                name = "lemonade-rpc-worker";
                excludeShellChecks = [ "SC2086" ];
                text = ''
                  exec ${rpcWorkerCommand}
                '';
              };

              healthWrapper = pkgs.writeShellApplication {
                name = "lemonade-health-wrapper";
                runtimeInputs = [
                  lemonadePkg
                  pkgs.procps
                ];
                excludeShellChecks = [ "SC2086" ];
                text = ''
                  INTERVAL=${toString healthCheckInterval}
                  THRESHOLD=${toString healthCheckThreshold}
                  GRACE=${toString healthCheckGrace}

                  # Start lemonade-router, forwarding all arguments
                  lemonade-router "$@" &
                  ROUTER_PID=$!

                  cleanup() {
                    kill -TERM "$ROUTER_PID" 2>/dev/null || true
                    wait "$ROUTER_PID" 2>/dev/null || true
                    exit 0
                  }
                  trap cleanup TERM INT

                  # Count llama-server processes in the service cgroup
                  count_backends() {
                    local cgroup="/sys/fs/cgroup/system.slice/lemonade.service/cgroup.procs"
                    if [ -f "$cgroup" ]; then
                      local c=0
                      while read -r pid; do
                        if [ "$(cat "/proc/$pid/comm" 2>/dev/null)" = "llama-server" ]; then
                          c=$((c + 1))
                        fi
                      done < "$cgroup"
                      echo "$c"
                    else
                      pgrep -cx llama-server 2>/dev/null || echo 0
                    fi
                  }

                  # Wait for grace period before starting health checks
                  elapsed=0
                  while [ "$elapsed" -lt "$GRACE" ] && kill -0 "$ROUTER_PID" 2>/dev/null; do
                    sleep "$INTERVAL"
                    elapsed=$((elapsed + INTERVAL))
                  done

                  BACKEND_SEEN=false
                  MISS_COUNT=0

                  while kill -0 "$ROUTER_PID" 2>/dev/null; do
                    sleep "$INTERVAL"
                    kill -0 "$ROUTER_PID" 2>/dev/null || break

                    BACKEND_COUNT=$(count_backends)

                    if [ "$BACKEND_COUNT" -gt 0 ]; then
                      BACKEND_SEEN=true
                      MISS_COUNT=0
                    elif [ "$BACKEND_SEEN" = true ]; then
                      MISS_COUNT=$((MISS_COUNT + 1))
                      echo "WARNING: llama-server backend not found (miss $MISS_COUNT/$THRESHOLD)"
                      if [ "$MISS_COUNT" -ge "$THRESHOLD" ]; then
                        echo "ERROR: backend gone for $((MISS_COUNT * INTERVAL))s, restarting service"
                        kill -TERM "$ROUTER_PID" 2>/dev/null || true
                        wait "$ROUTER_PID" 2>/dev/null || true
                        exit 1
                      fi
                    fi
                  done

                  wait "$ROUTER_PID" 2>/dev/null
                '';
              };
            in
            {
              assertions = [
                {
                  assertion = !clusterRpcClient || rpcWorkerEndpoints != [ ];
                  message = "Lemonade clusterRpcClient requires clusterRpcWorkers or vllm-cluster-network worker addresses.";
                }
                {
                  assertion = !clusterRpcClient || !hasManualRpcArg;
                  message = "Lemonade clusterRpcClient manages --rpc automatically; remove manual --rpc from extraArgs.";
                }
                {
                  assertion = !clusterRpcWorker || clusterRpcBindAddress != null;
                  message = "Lemonade clusterRpcWorker requires clusterRpcBindHost or vllm-cluster-network local address.";
                }
              ];

              # Install the lemonade package system-wide for CLI access
              environment.systemPackages = [ lemonadePkg ];

              systemd.services = {
                lemonade = {
                  description = "Lemonade LLM Server";
                  after = [ "network-online.target" ];
                  wants = [ "network-online.target" ];
                  wantedBy = [ "multi-user.target" ];
                  # lemonade-router extracts downloaded Whisper/backend archives via tar/gzip/unzip.
                  path = [
                    pkgs.gnutar
                    pkgs.gzip
                    pkgs.unzip
                  ];

                  serviceConfig = {
                    # Write our managed config.json before starting
                    ExecStartPre =
                      let
                        preScript = pkgs.writeShellApplication {
                          name = "lemonade-pre";
                          text = ''
                            mkdir -p ${stateDir}
                            cp --no-preserve=mode ${configJson} ${stateDir}/config.json
                            cp --no-preserve=mode ${userModelsJson} ${stateDir}/user_models.json
                            cp --no-preserve=mode ${recipeOptionsJson} ${stateDir}/recipe_options.json
                          '';
                        };
                      in
                      lib.getExe preScript;

                    ExecStart =
                      if healthEnabled then
                        lib.concatStringsSep " " [
                          (lib.getExe healthWrapper)
                          "--host"
                          host
                          "--port"
                          (toString port)
                        ]
                      else
                        lib.concatStringsSep " " [
                          "${lemonadePkg}/bin/lemonade-router"
                          "--host"
                          host
                          "--port"
                          (toString port)
                        ];

                    Restart = "on-failure";
                    RestartSec = 10;
                    KillMode = "control-group";
                    TimeoutStopSec = 30;

                    # Root for GPU device access (kfd + dri)
                    User = "root";
                    Group = "root";
                    StateDirectory = "lemonade";
                  };

                  environment = {
                    HOME = stateDir;
                    LEMONADE_CACHE_DIR = stateDir;
                    LEMONADE_LLAMACPP_ROCM_BIN = "${llamacppPkg}/bin/llama-server";

                    # ROCm env for gfx1151
                    HSA_OVERRIDE_GFX_VERSION = "11.5.1";
                    HSA_ENABLE_SDMA = "0";
                    PYTORCH_ROCM_ARCH = "gfx1151";

                    # ROCm's code-object compiler (comgr) and the server log write to
                    # TMPDIR. Keep them on disk: other workloads can fill a tmpfs /tmp,
                    # and then no model loads.
                    TMPDIR = "/var/tmp";
                  };
                };

                lemonade-rpc-worker = lib.mkIf clusterRpcWorker {
                  description = "Lemonade llama.cpp RPC Worker";
                  after = [ "network-online.target" ];
                  wants = [ "network-online.target" ];
                  wantedBy = [ "multi-user.target" ];

                  serviceConfig = {
                    ExecStart = lib.getExe rpcWorker;
                    Restart = "on-failure";
                    RestartSec = 10;
                    User = "root";
                    Group = "root";
                    StateDirectory = "lemonade-rpc";
                    WorkingDirectory = "/var/lib/lemonade-rpc";
                  };

                  environment = {
                    HOME = "/var/lib/lemonade-rpc";
                    LLAMA_CACHE = "/var/lib/lemonade-rpc/cache";
                    HSA_OVERRIDE_GFX_VERSION = "11.5.1";
                    HSA_ENABLE_SDMA = "0";
                    PYTORCH_ROCM_ARCH = "gfx1151";
                    TMPDIR = "/var/tmp";
                  };
                };

                # Model pull service — runs after the server is up
                lemonade-model-pull = lib.mkIf (models != [ ]) {
                  description = "Pull Lemonade models";
                  after = [ "lemonade.service" ];
                  requires = [ "lemonade.service" ];
                  wantedBy = [ "multi-user.target" ];

                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                    Restart = "on-failure";
                    RestartSec = "30s";
                    ExecStart = lib.getExe pullScript;
                  };

                  environment = {
                    HOME = stateDir;
                    LEMONADE_CACHE_DIR = stateDir;
                  };
                };
              };

              networking.firewall = {
                # r[impl onix.network.tailnet_only_services]
                # The OpenAI-compatible API has no authentication; local clients use
                # loopback and remote ones (Rex) the tailnet.
                interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [ port ];
                # RPC workers bind the selected cluster-network address instead.
                allowedTCPPorts = lib.optionals clusterRpcWorker [ clusterRpcPort ];
              };
            };
        };
    };
  };
}
