# A Kiln fleet agent host: a headless herdr session named `kiln` for the
# agents the coordinator dispatches. Kiln reaches it locally on the
# coordinator and through a saved herdr machine elsewhere; it never uses the
# operator's default session, so dispatched agents stay out of his layout.
# Attach to watch them with `herdr --session kiln`.
#
# Kiln fetches each agent's commit from its worktree over ssh with Kiln's own
# key, which this host accepts only for git-upload-pack under the Kiln
# worktree root.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  fleet = import ./lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  kilnPackages = inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system};
  account = config.users.users.${fleet.user};
  uid = toString account.uid;
  hostName = config.networking.hostName;
  worktreeRoot = fleet.worktreeRoot hostName;
  fleetApiUrl =
    if hostName == fleet.coordinator then fleet.loopbackServerUrl else fleet.coordinatorIrohUrl;
  useIrohReporter = hostName != fleet.coordinator;
  clusterActive = config.onix.kilnFleet.cluster.enable or false;
  moltenActive = config.services.molten.enable or false;
  slurmActive = config.services.slurm.client.enable or false;
  requiredUnits = [
    "herdr-kiln.service"
    "mantle-rust-cache.service"
    "mantle-cas-http.service"
  ]
  ++ lib.optionals slurmActive [
    "slurmd.service"
    "munged.service"
  ]
  ++ lib.optionals (hostName == fleet.coordinator || clusterActive) [
    "kiln-fleet.service"
  ]
  ++ lib.optionals moltenActive [
    "molten-node.service"
  ];

  statusReporter = pkgs.writeShellScript "kiln-fleet-status-reporter" ''
    set -euo pipefail
    host=${lib.escapeShellArg hostName}
    api=${lib.escapeShellArg fleetApiUrl}
    kiln_fleet=${lib.escapeShellArg (lib.getExe kilnPackages.kiln-fleet)}
    ${lib.optionalString useIrohReporter ''
      export KILN_FLEET_IROH_KEY_FILE="$CREDENTIALS_DIRECTORY/iroh-key"
    ''}
    system_path="$(${pkgs.coreutils}/bin/readlink -f /run/current-system)"
    raw_rev="$(/run/current-system/sw/bin/nixos-version --json 2>/dev/null | ${pkgs.jq}/bin/jq -r '.configurationRevision // empty' || true)"
    observed_rev="''${raw_rev%-dirty}"
    now_ms="$(${pkgs.coreutils}/bin/date +%s%3N)"

    drift_json="$("$kiln_fleet" drift --server "$api" 2>/dev/null || echo '{}')"
    target_rev="$(${pkgs.jq}/bin/jq -r --arg h "$host" '.machines[$h].spec.target_rev // empty' <<<"$drift_json" 2>/dev/null || true)"
    spec_gen="$(${pkgs.jq}/bin/jq -r --arg h "$host" '.machines[$h].spec.spec_generation // 0' <<<"$drift_json" 2>/dev/null || echo 0)"
    observed_gen=0
    if [ -n "$observed_rev" ] && [ -n "$target_rev" ] && [ "$observed_rev" = "$target_rev" ]; then
      observed_gen="$spec_gen"
    else
      profile_link="$(${pkgs.coreutils}/bin/readlink /nix/var/nix/profiles/system 2>/dev/null || true)"
      if [[ "$profile_link" =~ system-([0-9]+)-link$ ]]; then
        observed_gen="''${BASH_REMATCH[1]}"
      fi
    fi

    unhealthy=()
    for unit in ${lib.concatMapStringsSep " " lib.escapeShellArg requiredUnits}; do
      if ! /run/current-system/sw/bin/systemctl is-active --quiet "$unit"; then
        unhealthy+=("$unit")
      fi
    done

    if [ "''${#unhealthy[@]}" -eq 0 ]; then
      ready_status="true"
      ready_reason="host units active"
      smoke_status="true"
      smoke_reason="host services active"
      degraded_reason=""
    else
      ready_status="false"
      ready_reason="inactive units: ''${unhealthy[*]}"
      smoke_status="false"
      smoke_reason="inactive units: ''${unhealthy[*]}"
      degraded_reason="inactive units: ''${unhealthy[*]}"
    fi

    payload="$(${pkgs.jq}/bin/jq -n \
      --arg rev "$observed_rev" \
      --argjson gen "$observed_gen" \
      --arg sys "$system_path" \
      --argjson now "$now_ms" \
      --arg ready_status "$ready_status" \
      --arg ready_reason "$ready_reason" \
      --arg smoke_status "$smoke_status" \
      --arg smoke_reason "$smoke_reason" \
      --arg degraded_reason "$degraded_reason" \
      '{
        observed_rev: (if $rev == "" then null else $rev end),
        observed_generation: $gen,
        system_path: $sys,
        conditions: (
          [
            { kind: "ready", status: $ready_status, observed_generation: $gen, reason: $ready_reason, updated_ms: $now },
            { kind: "smoke_passed", status: $smoke_status, observed_generation: $gen, reason: $smoke_reason, updated_ms: $now }
          ] + (
            if $degraded_reason != "" then
              [{ kind: "degraded", status: "true", observed_generation: $gen, reason: $degraded_reason, updated_ms: $now }]
            else
              []
            end
          )
        )
      }')"

    # Wait briefly if kiln-fleet is mid-restart, and skip cleanly when the Raft
    # cluster has no quorum/leader (e.g. a peer is offline) so periodic status
    # reporting does not poison NixOS switch-to-configuration.
    health_json=""
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      health_json="$(${pkgs.curl}/bin/curl -fsS --max-time 2 "$api/v1/health" 2>/dev/null || true)"
      if [ -n "$health_json" ]; then
        break
      fi
      ${pkgs.coreutils}/bin/sleep 1
    done
    if [ -n "$health_json" ]; then
      cluster_enabled="$(${pkgs.jq}/bin/jq -r 'if .control_plane.cluster.enabled == true then "true" else "false" end' <<<"$health_json" 2>/dev/null || echo false)"
      has_quorum="$(${pkgs.jq}/bin/jq -r 'if .control_plane.cluster.has_quorum == false then "false" else "true" end' <<<"$health_json" 2>/dev/null || echo true)"
      if [ "$cluster_enabled" = "true" ] && [ "$has_quorum" != "true" ]; then
        echo "kiln-fleet-status-reporter: cluster has no quorum; deferring status report for $host" >&2
        exit 0
      fi
    fi

    reported=0
    for _ in 1 2 3; do
      if printf '%s' "$payload" | "$kiln_fleet" report-status --machine "$host" --server "$api" >/dev/null; then
        reported=1
        break
      fi
      ${pkgs.coreutils}/bin/sleep 1
    done
    if [ "$reported" -ne 1 ]; then
      echo "kiln-fleet-status-reporter: failed to report status for $host via $api" >&2
      exit 1
    fi
  '';

  uploadPackOnly = pkgs.writeShellScript "kiln-fleet-upload-pack" ''
    set -eu
    request=''${SSH_ORIGINAL_COMMAND:-}
    case "$request" in
      "git-upload-pack '"*"'") ;;
      *)
        echo "kiln-fleet: only git-upload-pack is allowed" >&2
        exit 1
        ;;
    esac
    path=''${request#git-upload-pack \'}
    path=''${path%\'}
    case "$path" in
      *..* | *\'*)
        echo "kiln-fleet: refused path" >&2
        exit 1
        ;;
      ${worktreeRoot}/*) ;;
      *)
        echo "kiln-fleet: only Kiln worktrees can be fetched" >&2
        exit 1
        ;;
    esac
    exec ${pkgs.git}/bin/git-upload-pack "$path"
  '';
in
{
  imports = [
    # inputs.kiln-fleet.nixosModules.disk-gc is imported at top-level
    # inventory/tags/nixos.nix so OnixOS machines (like aspen2) avoid infinite
    # recursion during `imports` resolution.
    ./iroh-discovery.nix
    ../mantle-fleet/default.nix
    ../aspen-fabric/default.nix
  ];

  onix.kilnFleet.irohDiscovery.enable = lib.mkDefault true;

  # Hourly garbage collection of stale scratch Cargo targets so agent hosts
  # (especially aspen1, aspen2, and aspen3 /tmp and /var/tmp) never hit 0B free.
  #
  # `kiln disk-gc --worktree-gc` invokes `onix-worktree-gc --apply` without a
  # `--claims-url` override, which defaults to `http://127.0.0.1:8095/v1/claims`.
  # That collides with `music-assistant:8095` on aspen1 and aspen2, whose local
  # Kiln Raft voter loopback API listens on `127.0.0.1:8096`. On those voters,
  # keep `runWorktreeGc = false` in `kiln disk-gc` and run `onix-worktree-gc`
  # in `ExecStartPost` with the host's real local Kiln API URL (`--claims-url`).
  environment.variables.KILN_CLAIMS_URL =
    let
      clusterNode = fleet.clusterNodes.${hostName} or null;
    in
    if clusterNode != null then
      "http://127.0.0.1:${toString clusterNode.apiPort}/v1/claims"
    else
      "${fleet.serverUrl}/v1/claims";

  services.kiln.diskGc =
    let
      clusterNode = fleet.clusterNodes.${hostName} or null;
      hasLocalKiln8095 = clusterNode != null && clusterNode.apiPort == 8095;
    in
    {
      enable = true;
      package = kilnPackages.default;
      inherit (fleet) user;
      calendar = "hourly";
      minFreeGiB = 20;
      tmpRoots = [
        "/tmp"
        "/var/tmp"
      ];
      cargoTargetRoots = [ "${account.home}/.cargo-target" ];
      runWorktreeGc = hasLocalKiln8095;
      worktreeWritablePaths = lib.optionals hasLocalKiln8095 [
        "${account.home}/.local/state/worktrees"
        "${account.home}/git"
      ];
    };

  systemd.services.kiln-disk-gc =
    let
      clusterNode = fleet.clusterNodes.${hostName} or null;
      hasLocalKilnAltPort = clusterNode != null && clusterNode.apiPort != 8095;
      altClaimsUrl = "http://127.0.0.1:${toString clusterNode.apiPort}/v1/claims";
    in
    lib.mkIf hasLocalKilnAltPort {
      serviceConfig = {
        ReadWritePaths = lib.mkAfter [
          "-${account.home}/.local/state/worktrees"
          "-${account.home}/git"
        ];
        ExecStartPost = "${lib.getExe kilnPackages.onix-worktree-gc} scan --apply --json --claims-url ${lib.escapeShellArg altClaimsUrl}";
      };
    };

  users.users.${fleet.user}.openssh.authorizedKeys.keys = lib.optional (
    fleet.sshPublicKey != null
  ) ''restrict,command="${uploadPackOnly}" ${fleet.sshPublicKey}'';

  systemd.tmpfiles.rules = [
    "d ${builtins.dirOf worktreeRoot} 0700 ${fleet.user} ${account.group} -"
    "d ${worktreeRoot} 0700 ${fleet.user} ${account.group} -"
  ];

  systemd.services.herdr-kiln = {
    description = "Headless herdr session for Kiln-dispatched agents";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    # A restart stops every pane, so a switch must not kill dispatched agents;
    # restart it by hand after a herdr update.
    restartIfChanged = false;
    # Panes start the user's login shell, which sets the agents' PATH; ssh
    # and the agents need the runtime directory that lingering keeps.
    environment = {
      HOME = account.home;
      SHELL = "/run/current-system/sw/bin/fish";
      XDG_RUNTIME_DIR = "/run/user/${uid}";
    };
    path = [
      "/etc/profiles/per-user/${fleet.user}"
      "/run/current-system/sw"
    ];
    serviceConfig = {
      User = fleet.user;
      ExecStart = "${lib.getExe pkgs.herdr} --session ${fleet.herdrSession} server";
      ExecStop = "${lib.getExe pkgs.herdr} --session ${fleet.herdrSession} server stop";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Periodically report observed NixOS revision, system path, and core service
  # health to the Kiln fleet coordinator (inside the 120s status freshness bound).
  systemd.services.kiln-fleet-status-reporter = {
    description = "Report observed host generation and health to Kiln Fleet";
    after = [
      "network-online.target"
      "herdr-kiln.service"
      "kiln-fleet.service"
    ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      ExecStart = "${statusReporter}";
    }
    // lib.optionalAttrs useIrohReporter {
      LoadCredential = [ "iroh-key:/var/lib/kiln-fleet/iroh-secret.key" ];
    };
  };

  systemd.timers.kiln-fleet-status-reporter = {
    description = "Periodic host status heartbeat to Kiln Fleet";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "60s";
      AccuracySec = "5s";
    };
  };
}
