# Zero-Trust Content-Addressed Noble UCM & Iroh QUIC Store Clan Service Module
#
# Packages hardened systemd units for:
#   - noble-ucm-serve.service (authenticated Iroh QUIC + 4 KiB Bao UCM sync)
#   - noble-ucm-cache-serve.service (NPC1 proof/fuzz/test HAMT QUIC sync)
#   - noble-ucm-gc.{service,timer} (bounded shallow-history compaction via `noble ucm gc --keep-last`)
#   - noble-ucm-health-probe.{service,timer} (Prometheus textfile telemetry via `ucm-health`)
#
# Fail-closed assertions mirror noble-lang's TransportBindProfile::AuthenticatedBind invariants:
# non-loopback binds require a 0600 secret key and non-empty peer allowlist, default read-only,
# and push peers must be an explicit subset of allowedPeers.
{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };

  serviceName = "noble-ucm";
  serviceUser = serviceName;
  serviceGroup = serviceName;
  restartDelay = "5s";
  maxGcHistoryDepth = 4096;

  isLoopbackBind =
    addr:
    lib.hasPrefix "127." addr
    || lib.hasPrefix "[::1]:" addr
    || lib.hasPrefix "localhost:" addr;
in
{
  _class = "clan.service";

  manifest = {
    name = "noble-ucm-store";
    description = "Zero-trust content-addressed Noble UCM store and authenticated Iroh QUIC sync daemons";
    readme = "Runs hardened noble-iroh-store ucm-serve, NPC1 proof-cache sync, bounded GC compaction, and Prometheus health probing";
    categories = [
      "Build"
      "Networking"
      "Security"
    ];
  };

  roles.peer = {
    description = "Fleet host running authenticated Noble UCM + NPC1 proof-cache QUIC services";
    interface = mkSettings.mkInterface schema.peer;

    perInstance =
      { extendSettings, ... }:
      {
        nixosModule =
          {
            lib,
            pkgs,
            ...
          }:
          let
            ms = import ../../lib/mk-settings.nix { inherit lib; };
            cfg = extendSettings (ms.mkDefaults schema.peer);

            nonLoopbackUcm = !(isLoopbackBind cfg.bindAddr);
            nonLoopbackCache = cfg.cacheServeEnable && !(isLoopbackBind cfg.cacheBindAddr);
            useAuthBind = nonLoopbackUcm || nonLoopbackCache || (cfg.allowedPeers != [ ]);
            pushSubsetOk = lib.all (p: lib.elem p cfg.allowedPeers) cfg.allowPushPeers;

            extractBindHost =
              addr:
              if lib.hasPrefix "[" addr then
                "${lib.head (lib.splitString "]" addr)}]"
              else
                lib.head (lib.splitString ":" addr);
            ucmProbeBindAddr = "${extractBindHost cfg.bindAddr}:0";
            cacheProbeBindAddr = "${extractBindHost cfg.cacheBindAddr}:0";

            probeKeyFile = "/var/lib/${serviceName}/health-probe-ed25519.key";
            probePeerIdFile = "/var/lib/${serviceName}/health-probe.peer-id";

            authFlags =
              lib.optionals useAuthBind (
                [
                  "--secret-key-file"
                  cfg.secretKeyFile
                ]
                ++ lib.concatMap (p: [
                  "--allow-peer"
                  p
                ]) cfg.allowedPeers
              );

            pushFlags =
              if cfg.pushMode == "read-only" then
                [ "--read-only" ]
              else
                lib.concatMap (p: [
                  "--allow-push-peer"
                  p
                ]) cfg.allowPushPeers;

            ucmServeArgs =
              [
                cfg.irohStoreBinary
                "ucm-serve"
                "--store-dir"
                cfg.storeDir
              ]
              ++ lib.optionals useAuthBind [
                "--bind-addr"
                cfg.bindAddr
              ]
              ++ authFlags
              ++ pushFlags;

            cacheServeArgs =
              [
                cfg.irohStoreBinary
                "ucm-cache-sync"
                "serve"
                "--store-dir"
                cfg.storeDir
              ]
              ++ lib.optionals useAuthBind [
                "--bind-addr"
                cfg.cacheBindAddr
              ]
              ++ authFlags;

            mkServeWrapper =
              {
                name,
                addrFile,
                baseArgs,
              }:
              pkgs.writeShellApplication {
                inherit name;
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.jq
                ];
                text = ''
                  set -euo pipefail
                  cmd=(${lib.escapeShellArgs baseArgs})
                  ${lib.optionalString (cfg.healthProbeEnable && useAuthBind) ''
                    if [ -s "${probePeerIdFile}" ]; then
                      probe_peer_id=$(tr -d '[:space:]' < "${probePeerIdFile}")
                      if [ -n "$probe_peer_id" ]; then
                        cmd+=(--allow-peer "$probe_peer_id")
                      fi
                    fi
                  ''}
                  fifo="/run/${serviceName}/${name}.stdout.fifo.$$"
                  rm -f "$fifo"
                  mkfifo -m 0600 "$fifo"
                  child_pid=""
                  trap 'rm -f "$fifo"' EXIT
                  trap 'if [ -n "$child_pid" ]; then kill -TERM "$child_pid" 2>/dev/null || true; wait "$child_pid" 2>/dev/null || true; fi; rm -f "$fifo"' TERM INT

                  "''${cmd[@]}" >"$fifo" &
                  child_pid=$!
                  exec 3<"$fifo"
                  if IFS= read -r banner <&3; then
                    printf '%s\n' "$banner"
                    tmp_addr="${addrFile}.tmp.$$"
                    if printf '%s\n' "$banner" | jq -ce '.endpoint_addr' >"$tmp_addr"; then
                      chmod 0640 "$tmp_addr"
                      mv -f "$tmp_addr" "${addrFile}"
                    else
                      rm -f "$tmp_addr"
                    fi
                  fi
                  cat <&3 &
                  drain_pid=$!
                  wait "$child_pid"
                  rc=$?
                  wait "$drain_pid" 2>/dev/null || true
                  exit "$rc"
                '';
              };

            ucmServeWrapper = mkServeWrapper {
              name = "${serviceName}-serve-wrapper";
              addrFile = "/run/${serviceName}/ucm-serve.addr.json";
              baseArgs = ucmServeArgs;
            };

            cacheServeWrapper = mkServeWrapper {
              name = "${serviceName}-cache-serve-wrapper";
              addrFile = "/run/${serviceName}/cache-serve.addr.json";
              baseArgs = cacheServeArgs;
            };

            initScript = pkgs.writeShellApplication {
              name = "${serviceName}-preflight";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.jq
              ];
              text = ''
                set -euo pipefail
                install -d -m 0700 "${cfg.storeDir}"
                if [ ! -f "${cfg.storeDir}/ucm-branches/main.head" ]; then
                  "${cfg.nobleBinary}" ucm init --store "${cfg.storeDir}" --json >/dev/null
                fi
                ${lib.optionalString cfg.autoGenerateKey ''
                  if [ ! -f "${cfg.secretKeyFile}" ]; then
                    "${cfg.irohStoreBinary}" ucm-keygen --out "${cfg.secretKeyFile}" --json >/dev/null
                  fi
                ''}
                ${lib.optionalString (cfg.healthProbeEnable && useAuthBind) ''
                  if [ ! -f "${probeKeyFile}" ] || [ ! -s "${probePeerIdFile}" ]; then
                    probe_json=$("${cfg.irohStoreBinary}" ucm-keygen --out "${probeKeyFile}" --force --json)
                    printf '%s\n' "$probe_json" | jq -er '.endpoint_id' > "${probePeerIdFile}.tmp.$$"
                    chmod 0600 "${probePeerIdFile}.tmp.$$"
                    mv -f "${probePeerIdFile}.tmp.$$" "${probePeerIdFile}"
                  fi
                ''}
                ${lib.optionalString (cfg.lmsReleasePubkeyFile != null) ''
                  test -r "${cfg.lmsReleasePubkeyFile}"
                ''}
              '';
            };

            healthProbeScript = pkgs.writeShellApplication {
              name = "${serviceName}-health-probe";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.jq
              ];
              text = ''
                set -euo pipefail
                out_dir="${cfg.prometheusTextfileDir}"
                install -d -m 0755 "$out_dir"
                tmp="$out_dir/.noble_ucm.prom.$$"
                trap 'rm -f "$tmp"' EXIT

                ucm_up=0
                ucm_addr="/run/${serviceName}/ucm-serve.addr.json"
                if [ -s "$ucm_addr" ]; then
                  probe_args=(ucm-health --peer-addr-json "$ucm_addr" --json)
                  ${lib.optionalString useAuthBind ''
                    if [ -f "${probeKeyFile}" ]; then
                      self_id=$(jq -er '.id' "$ucm_addr")
                      probe_args+=(--bind-addr "${ucmProbeBindAddr}" --secret-key-file "${probeKeyFile}" --allow-peer "$self_id")
                    fi
                  ''}
                  if resp=$("${cfg.irohStoreBinary}" "''${probe_args[@]}" 2>/dev/null); then
                    ucm_up=1
                    served=$(printf '%s' "$resp" | jq -r '.served_requests // 0')
                    rejected=$(printf '%s' "$resp" | jq -r '.rejected_unauthorized_peers // 0')
                    blobs=$(printf '%s' "$resp" | jq -r '.blobs_served // 0')
                    bytes=$(printf '%s' "$resp" | jq -r '.bytes_served // 0')
                    {
                      echo "# HELP noble_ucm_sync_up Whether noble-ucm-serve answered ucm-health (1=up, 0=down)"
                      echo "# TYPE noble_ucm_sync_up gauge"
                      echo "noble_ucm_sync_up 1"
                      echo "# TYPE noble_ucm_sync_served_requests_total counter"
                      echo "noble_ucm_sync_served_requests_total $served"
                      echo "# TYPE noble_ucm_sync_rejected_unauthorized_peers_total counter"
                      echo "noble_ucm_sync_rejected_unauthorized_peers_total $rejected"
                      echo "# TYPE noble_ucm_sync_blobs_served_total counter"
                      echo "noble_ucm_sync_blobs_served_total $blobs"
                      echo "# TYPE noble_ucm_sync_bytes_served_total counter"
                      echo "noble_ucm_sync_bytes_served_total $bytes"
                    } > "$tmp"
                  fi
                fi
                if [ "$ucm_up" -eq 0 ]; then
                  {
                    echo "# HELP noble_ucm_sync_up Whether noble-ucm-serve answered ucm-health (1=up, 0=down)"
                    echo "# TYPE noble_ucm_sync_up gauge"
                    echo "noble_ucm_sync_up 0"
                  } > "$tmp"
                fi

                ${lib.optionalString cfg.cacheServeEnable ''
                  cache_up=0
                  cache_addr="/run/${serviceName}/cache-serve.addr.json"
                  if [ -s "$cache_addr" ]; then
                    cache_probe_args=(ucm-health --peer-addr-json "$cache_addr" --cache-server --json)
                    ${lib.optionalString useAuthBind ''
                      if [ -f "${probeKeyFile}" ]; then
                        cache_self_id=$(jq -er '.id' "$cache_addr")
                        cache_probe_args+=(--bind-addr "${cacheProbeBindAddr}" --secret-key-file "${probeKeyFile}" --allow-peer "$cache_self_id")
                      fi
                    ''}
                    if cresp=$("${cfg.irohStoreBinary}" "''${cache_probe_args[@]}" 2>/dev/null); then
                      cache_up=1
                      c_served=$(printf '%s' "$cresp" | jq -r '.served_requests // 0')
                      c_rejected=$(printf '%s' "$cresp" | jq -r '.rejected_unauthorized_peers // 0')
                      c_blobs=$(printf '%s' "$cresp" | jq -r '.blobs_served // 0')
                      c_bytes=$(printf '%s' "$cresp" | jq -r '.bytes_served // 0')
                      {
                        echo "# HELP noble_ucm_cache_sync_up Whether noble-ucm-cache-serve answered ucm-health (1=up, 0=down)"
                        echo "# TYPE noble_ucm_cache_sync_up gauge"
                        echo "noble_ucm_cache_sync_up 1"
                        echo "# TYPE noble_ucm_cache_sync_served_requests_total counter"
                        echo "noble_ucm_cache_sync_served_requests_total $c_served"
                        echo "# TYPE noble_ucm_cache_sync_rejected_unauthorized_peers_total counter"
                        echo "noble_ucm_cache_sync_rejected_unauthorized_peers_total $c_rejected"
                        echo "# TYPE noble_ucm_cache_sync_blobs_served_total counter"
                        echo "noble_ucm_cache_sync_blobs_served_total $c_blobs"
                        echo "# TYPE noble_ucm_cache_sync_bytes_served_total counter"
                        echo "noble_ucm_cache_sync_bytes_served_total $c_bytes"
                      } >> "$tmp"
                    fi
                  fi
                  if [ "$cache_up" -eq 0 ]; then
                    {
                      echo "# HELP noble_ucm_cache_sync_up Whether noble-ucm-cache-serve answered ucm-health (1=up, 0=down)"
                      echo "# TYPE noble_ucm_cache_sync_up gauge"
                      echo "noble_ucm_cache_sync_up 0"
                    } >> "$tmp"
                  fi
                ''}
                mv -f "$tmp" "$out_dir/noble_ucm.prom"
              '';
            };

            commonHardening = {
              User = serviceUser;
              Group = serviceGroup;
              StateDirectory = serviceName;
              StateDirectoryMode = "0700";
              UMask = "0077";
              NoNewPrivileges = true;
              PrivateTmp = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              ProtectKernelTunables = true;
              ProtectKernelModules = true;
              ProtectControlGroups = true;
              RestrictNamespaces = true;
              LockPersonality = true;
              SystemCallArchitectures = "native";
              ReadWritePaths = [
                cfg.storeDir
                (builtins.dirOf cfg.secretKeyFile)
              ];
              MemoryMax = cfg.memoryMax;
              CPUQuota = cfg.cpuQuota;
            };

            daemonRuntimeDir = {
              RuntimeDirectory = serviceName;
              RuntimeDirectoryMode = "0750";
              RuntimeDirectoryPreserve = "yes";
            };
          in
          {
            assertions = [
              {
                assertion = !useAuthBind || (cfg.allowedPeers != [ ]);
                message = "noble-ucm-store: non-loopback or authenticated bind requires a non-empty allowedPeers list (E_TRANSPORT_AUTH_REQUIRED)";
              }
              {
                assertion = !useAuthBind || (lib.hasPrefix "/" cfg.secretKeyFile);
                message = "noble-ucm-store: secretKeyFile must be an absolute path";
              }
              {
                assertion = cfg.pushMode != "allow-authorized-peers" || (cfg.allowPushPeers != [ ]);
                message = "noble-ucm-store: pushMode = 'allow-authorized-peers' requires at least one allowPushPeers entry";
              }
              {
                assertion = (!useAuthBind) || cfg.pushMode != "allow-authorized-peers" || pushSubsetOk;
                message = "noble-ucm-store: every allowPushPeers entry must also be present in allowedPeers";
              }
              {
                assertion = !cfg.gcEnable || (cfg.gcKeepLast >= 1 && cfg.gcKeepLast <= maxGcHistoryDepth);
                message = "noble-ucm-store: gcKeepLast must be within 1..=${toString maxGcHistoryDepth}";
              }
              {
                assertion = cfg.lmsReleasePubkeyFile == null || lib.hasPrefix "/" cfg.lmsReleasePubkeyFile;
                message = "noble-ucm-store: lmsReleasePubkeyFile must be an absolute path when set";
              }
            ];

            users.users.${serviceUser} = {
              isSystemUser = true;
              group = serviceGroup;
              home = "/var/lib/${serviceName}";
              createHome = false;
            };
            users.groups.${serviceGroup} = { };

            systemd.services."${serviceName}-serve" = {
              description = "Noble UCM Content-Addressed Store Authenticated Iroh QUIC Server";
              wantedBy = [ "multi-user.target" ];
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              serviceConfig = commonHardening // daemonRuntimeDir // {
                ExecStartPre = "${initScript}/bin/${serviceName}-preflight";
                ExecStart = "${ucmServeWrapper}/bin/${serviceName}-serve-wrapper";
                Restart = "always";
                RestartSec = restartDelay;
              };
            };

            systemd.services."${serviceName}-cache-serve" = lib.mkIf cfg.cacheServeEnable {
              description = "Noble NPC1 Proof/Fuzz/Test Cache Authenticated Iroh QUIC Server";
              wantedBy = [ "multi-user.target" ];
              wants = [ "network-online.target" ];
              after = [
                "network-online.target"
                "${serviceName}-serve.service"
              ];
              serviceConfig = commonHardening // daemonRuntimeDir // {
                ExecStart = "${cacheServeWrapper}/bin/${serviceName}-cache-serve-wrapper";
                Restart = "always";
                RestartSec = restartDelay;
              };
            };

            systemd.services."${serviceName}-gc" = lib.mkIf cfg.gcEnable {
              description = "Noble UCM Unified Store GC & Bounded Shallow History Compaction";
              serviceConfig = commonHardening // {
                Type = "oneshot";
                Nice = 19;
                IOSchedulingClass = "idle";
                CPUSchedulingPolicy = "idle";
                ExecStart = lib.escapeShellArgs [
                  cfg.nobleBinary
                  "ucm"
                  "gc"
                  "--store"
                  cfg.storeDir
                  "--keep-last"
                  (toString cfg.gcKeepLast)
                  "--json"
                ];
              };
            };

            systemd.timers."${serviceName}-gc" = lib.mkIf cfg.gcEnable {
              description = "Periodic Noble UCM Unified Store GC Timer";
              wantedBy = [ "timers.target" ];
              timerConfig = {
                OnCalendar = cfg.gcSchedule;
                RandomizedDelaySec = "15m";
                Persistent = true;
              };
            };

            systemd.services."${serviceName}-health-probe" = lib.mkIf cfg.healthProbeEnable {
              description = "Noble UCM Health Telemetry Exporter (Prometheus Textfile)";
              serviceConfig = commonHardening // {
                Type = "oneshot";
                ReadOnlyPaths = [ "/run/${serviceName}" ];
                ReadWritePaths = [ cfg.prometheusTextfileDir ];
                ExecStart = "${healthProbeScript}/bin/${serviceName}-health-probe";
              };
            };

            systemd.timers."${serviceName}-health-probe" = lib.mkIf cfg.healthProbeEnable {
              description = "Periodic Noble UCM Health Probe Timer";
              wantedBy = [ "timers.target" ];
              timerConfig = {
                OnBootSec = "1m";
                OnUnitActiveSec = "1m";
              };
            };
          };
      };
  };
}
