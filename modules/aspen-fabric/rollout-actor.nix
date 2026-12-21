# Declarative Aspen World-Commit fleet rollout actor NixOS module.
#
# Watches signed World-Commit generation intents replicated over Aspen Raft,
# fetches signed Mantle/Nix closures over Ed25519-pinned `iroh-blobs` from LAN
# CAS peers, enforces strict Raft quorum drain safety (at most 1 voter draining
# at a time across britton-desktop, aspen1, aspen2), runs post-switch smoke
# gates, and automatically rolls back to the previous generation on failure.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  fleet = import ../kiln-fleet/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  cfg = config.onix.aspenFabric.rolloutActor;
  json = pkgs.formats.json { };
  hostName = config.networking.hostName;
  isVoter = builtins.hasAttr hostName fleet.clusterNodes;
  voterHosts = lib.sort builtins.lessThan (lib.attrNames fleet.clusterNodes);
  quorumSize = (builtins.length voterHosts) / 2 + 1;

  rolloutPolicyFile = json.generate "aspen-rollout-actor-policy.json" {
    schema = "aspen.world-commit.rollout-actor.v1";
    node_id = hostName;
    is_raft_voter = isVoter;
    quorum_safety = {
      voters = voterHosts;
      quorum_size = quorumSize;
      max_concurrent_draining_voters = cfg.maxConcurrentDrainingVoters;
      require_healthy_quorum_before_drain = true;
      drain_lease_ttl_seconds = cfg.drainLeaseTtlSeconds;
    };
    closure_fetch = {
      transport = "iroh-blobs";
      cas_peers_file = "/etc/kiln/mantle-cas-peers.json";
      verify_ed25519_signatures = true;
      allow_public_relays = false;
    };
    activation = {
      auto_rollback = cfg.autoRollback;
      smoke_timeout_seconds = cfg.smokeTimeoutSeconds;
      required_units = cfg.requiredSmokeUnits;
      kiln_server_url =
        if isVoter then
          "http://127.0.0.1:${toString fleet.clusterNodes.${hostName}.apiPort}"
        else
          fleet.coordinatorIrohUrl;
    };
    poll_interval_seconds = cfg.pollIntervalSeconds;
  };

  casHttpCfg = config.onix.mantleFleet.casHttp or {
    bindAddress = "127.0.0.1";
    port = 7780;
  };
  casHealthUrl = "http://${casHttpCfg.bindAddress}:${toString casHttpCfg.port}/v1/cas/health";
  voterHealthUrl =
    if isVoter then
      "http://127.0.0.1:${toString fleet.clusterNodes.${hostName}.apiPort}/v1/health"
    else
      "";

  smokeGateScript = pkgs.writeShellApplication {
    name = "aspen-rollout-smoke-gate";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      set -euo pipefail
      max_attempts=15
      last_error=""

      for attempt in $(seq 1 "$max_attempts"); do
        failed=0
        last_error=""

        for unit in ${lib.concatMapStringsSep " " lib.escapeShellArg cfg.requiredSmokeUnits}; do
          if ! /run/current-system/sw/bin/systemctl is-active --quiet "$unit"; then
            last_error="unit inactive: $unit"
            failed=1
            break
          fi
        done

        if [ "$failed" -eq 0 ]; then
          if ! curl -fsS --max-time 5 ${lib.escapeShellArg casHealthUrl} >/dev/null 2>&1; then
            last_error="mantle-cas-http unhealthy (${casHealthUrl})"
            failed=1
          fi
        fi

        ${lib.optionalString isVoter ''
          if [ "$failed" -eq 0 ]; then
            if ! curl -fsS --max-time 5 ${lib.escapeShellArg voterHealthUrl} >/dev/null 2>&1; then
              last_error="local kiln-fleet voter unhealthy (${voterHealthUrl})"
              failed=1
            fi
          fi
        ''}

        if [ "$failed" -eq 0 ]; then
          echo "OK   aspen-rollout-smoke-gate: all required units and quorum health checks passed (attempt $attempt/$max_attempts)"
          exit 0
        fi

        if [ "$attempt" -lt "$max_attempts" ]; then
          sleep 1
        fi
      done

      echo "FAIL aspen-rollout-smoke-gate: $last_error after $max_attempts attempts" >&2
      exit 1
    '';
  };

  rolloutApplyScript = pkgs.writeShellApplication {
    name = "aspen-rollout-apply";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.nix
      smokeGateScript
    ];
    text = ''
      set -euo pipefail
      target_toplevel="''${1:-}"
      if [ -z "$target_toplevel" ] || [ ! -x "$target_toplevel/bin/switch-to-configuration" ]; then
        echo "usage: aspen-rollout-apply <signed-toplevel-store-path>" >&2
        exit 64
      fi

      system_profile="/nix/var/nix/profiles/system"
      prev_gen="$(readlink -f /run/current-system)"
      if [ -z "$prev_gen" ] || [ ! -x "$prev_gen/bin/switch-to-configuration" ]; then
        echo "CRITICAL aspen-rollout-apply: cannot resolve executable previous generation ($prev_gen)" >&2
        exit 99
      fi

      rolling_back=0
      committed=0

      rollback() {
        local reason="''${1:-activation or smoke gate failed}"
        if [ "$rolling_back" -ne 0 ]; then
          return 0
        fi
        rolling_back=1
        echo "aspen-rollout-apply: $reason; rolling back to $prev_gen" >&2
        if ! nix-env -p "$system_profile" --set "$prev_gen"; then
          echo "CRITICAL aspen-rollout-apply: failed restoring $system_profile to $prev_gen" >&2
          exit 99
        fi
        if ! "$prev_gen/bin/switch-to-configuration" switch; then
          echo "CRITICAL aspen-rollout-apply: rollback switch-to-configuration to $prev_gen failed" >&2
          exit 99
        fi
        echo "aspen-rollout-apply: rollback to $prev_gen succeeded" >&2
        exit 1
      }

      on_interrupt() {
        if [ "$committed" -eq 0 ]; then
          ${if cfg.autoRollback then ''rollback "interrupted mid-switch"'' else ''
            echo "FAIL aspen-rollout-apply: interrupted mid-switch before commit" >&2
            exit 1
          ''}
        fi
      }
      trap on_interrupt INT TERM HUP

      echo "aspen-rollout-apply: switching from $prev_gen -> $target_toplevel"

      if ! nix-env -p "$system_profile" --set "$target_toplevel"; then
        echo "FAIL aspen-rollout-apply: failed setting $system_profile to $target_toplevel" >&2
        exit 1
      fi

      if ! "$target_toplevel/bin/switch-to-configuration" switch; then
        ${if cfg.autoRollback then ''rollback "switch-to-configuration failed"'' else "exit 1"}
      fi

      if ! timeout ${toString cfg.smokeTimeoutSeconds} aspen-rollout-smoke-gate; then
        ${if cfg.autoRollback then ''rollback "smoke gate failed"'' else "exit 1"}
      fi

      committed=1
      trap - INT TERM HUP
      echo "OK   aspen-rollout-apply: committed $target_toplevel"
    '';
  };
in
{
  options.onix.aspenFabric.rolloutActor = {
    enable = lib.mkEnableOption ''
      Aspen World-Commit fleet rollout actor pulling signed Mantle closures via
      iroh-blobs with max-1-voter-draining quorum safety and automatic rollback
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system}.kiln-fleet;
      defaultText = lib.literalExpression "inputs.kiln-fleet.packages.\${pkgs.stdenv.hostPlatform.system}.kiln-fleet";
      description = "Package providing the Aspen/Kiln rollout actor runtime.";
    };

    maxConcurrentDrainingVoters = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
      description = "Maximum Raft voters permitted to drain simultaneously (strictly <= 1 for 3-voter quorum safety).";
    };

    drainLeaseTtlSeconds = lib.mkOption {
      type = lib.types.ints.between 30 1800;
      default = 300;
      description = "Distributed Raft drain-slot lease TTL in seconds before an abandoned drain auto-expires.";
    };

    pollIntervalSeconds = lib.mkOption {
      type = lib.types.ints.between 5 300;
      default = 15;
      description = "World-Commit target generation watch/poll interval in seconds.";
    };

    smokeTimeoutSeconds = lib.mkOption {
      type = lib.types.ints.between 10 300;
      default = 60;
      description = "Maximum time in seconds allowed for the post-switch smoke gate before triggering rollback.";
    };

    autoRollback = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Automatically roll back to `$PREV_GEN` when activation or the post-switch smoke gate fails.";
    };

    requiredSmokeUnits = lib.mkOption {
      type = lib.types.listOf lib.types.nonEmptyStr;
      default = [
        "mantle-cas-http.service"
        "mantle-rust-cache.service"
      ] ++ lib.optional isVoter "kiln-fleet.service";
      description = "Systemd units verified active by `aspen-rollout-smoke-gate` after switching.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.maxConcurrentDrainingVoters == 1;
        message = "onix.aspenFabric.rolloutActor.maxConcurrentDrainingVoters must be 1 to preserve 3-node Raft quorum safety";
      }
      {
        assertion = builtins.length voterHosts >= 3 && (builtins.length voterHosts - cfg.maxConcurrentDrainingVoters) >= quorumSize;
        message = "onix.aspenFabric.rolloutActor: draining ${toString cfg.maxConcurrentDrainingVoters} voter(s) out of ${toString (builtins.length voterHosts)} would violate Raft quorum (${toString quorumSize})";
      }
      {
        assertion = cfg.autoRollback;
        message = "onix.aspenFabric.rolloutActor.autoRollback must remain true for unattended World-Commit rollouts";
      }
      {
        assertion = cfg.requiredSmokeUnits != [ ];
        message = "onix.aspenFabric.rolloutActor.requiredSmokeUnits must be non-empty";
      }
    ];

    environment.etc."aspen-fabric/rollout-actor.json".source = rolloutPolicyFile;

    environment.systemPackages = [
      smokeGateScript
      rolloutApplyScript
    ];

    systemd.services.aspen-rollout-actor = {
      description = "Aspen World-Commit fleet rollout actor (iroh-blobs + quorum-safe switch + auto-rollback)";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "mantle-cas-http.service"
      ] ++ lib.optional isVoter "kiln-fleet.service";
      wants = [
        "network-online.target"
        "mantle-cas-http.service"
      ];
      # Never stop or restart the rollout actor during switch-to-configuration,
      # or an in-flight `aspen-rollout-apply` will SIGTERM itself mid-switch
      # before running its smoke gate or automatic rollback.
      restartIfChanged = false;
      stopIfChanged = false;
      path = [
        smokeGateScript
        rolloutApplyScript
        pkgs.coreutils
        pkgs.jq
        pkgs.nix
      ];
      serviceConfig = {
        Type = "simple";
        User = "root";
        StateDirectory = "aspen-rollout-actor";
        StateDirectoryMode = "0700";
        ExecStart = lib.concatStringsSep " " [
          "${lib.getExe cfg.package}"
          "rollout-actor"
          "--policy /etc/aspen-fabric/rollout-actor.json"
          "--apply-helper ${lib.getExe rolloutApplyScript}"
          "--smoke-helper ${lib.getExe smokeGateScript}"
          "--state-dir /var/lib/aspen-rollout-actor"
        ];
        Restart = "on-failure";
        RestartSec = 10;
        TimeoutStopSec = 60;
        KillSignal = "SIGTERM";
        UMask = "0077";
        ProtectHome = true;
        PrivateTmp = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
      };
    };
  };
}
