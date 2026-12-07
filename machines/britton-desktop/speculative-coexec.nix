# Speculative co-execution: background Lattice workflows that use idle capacity
# so the operator meets fixes and warm closures instead of failures and builds.
#
# - fix-before-you-look probes failed units and failing flake gates, patches
#   one failure in a copy-on-write sandbox with the local model, verifies the
#   patch there, and leaves an onix-deck Decision Card.
# - prewarm-closures builds the interactive hosts' closures so `onix-deploy`
#   only copies and switches.
#
# Both run as the operator inside agents.slice at Nice 15 with idle I/O and an
# 8G memory high-water mark, below interactive and control-plane work.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  operator = "brittonr";
  operatorAccount = config.users.users.${operator};
  operatorHome = operatorAccount.home;
  operatorUid = toString operatorAccount.uid;
  operatorRuntimeDir = "/run/user/${operatorUid}";
  stateDir = "${operatorHome}/.local/state/speculative-coexec";
  cardsDir = "${operatorHome}/.local/state/onix-deck/cards";
  repo = "${operatorHome}/git/onix-core";
  repoSlug = "onixcomputer/onix-core";
  hostName = config.networking.hostName;
  system = pkgs.stdenv.hostPlatform.system;
  nix = config.nix.package;
  systemd = config.systemd.package;
  onixWorktreeGc = inputs.kiln-fleet.packages.${system}.onix-worktree-gc;

  # The flake's `lattice` input (feb16b91) predates `run --allow-local-effects`
  # (lattice d41d2f54), so its headless runs fail every shell node. Run the
  # operator's current Lattice build until that pin moves past d41d2f54;
  # services gate on ConditionFileIsExecutable and speculative-coexec-run skips
  # cleanly (exit 0) when missing or too old.
  latticeExecutable = "${operatorHome}/.local/bin/lattice";

  workflowEtcDir = "onix/workflows/speculative";
  workflowDir = "/etc/${workflowEtcDir}";
  workflows = [
    "fix-before-you-look"
    "prewarm-closures"
  ];

  helper =
    name: runtimeInputs:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      text = builtins.readFile ./speculative-coexec/${name}.sh;
    };

  redact = helper "speculative-redact" [
    pkgs.gawk
    pkgs.gnused
  ];
  stageSandbox = helper "speculative-stage-sandbox" [
    pkgs.branchfs
    pkgs.coreutils
    pkgs.gitMinimal
    pkgs.jq
    pkgs.util-linux
    onixWorktreeGc
    systemd
  ];
  helpers = {
    inherit redact;
    probe = helper "speculative-probe-failures" [
      nix
      pkgs.coreutils
      pkgs.gawk
      pkgs.gitMinimal
      pkgs.gnugrep
      pkgs.jq
      redact
      systemd
    ];
    stage = stageSandbox;
    diagnose = helper "speculative-diagnose" [
      pkgs.coreutils
      pkgs.curl
      pkgs.gawk
      pkgs.gitMinimal
      pkgs.gnugrep
      pkgs.gnused
      pkgs.jq
      redact
    ];
    verify = helper "speculative-verify" [
      nix
      pkgs.coreutils
      pkgs.gitMinimal
      pkgs.gnused
      pkgs.jq
      redact
      stageSandbox
    ];
    emitCard = helper "speculative-emit-card" [
      pkgs.coreutils
      pkgs.jq
    ];
    applyCard = helper "speculative-apply-card" [
      pkgs.coreutils
      pkgs.gitMinimal
      pkgs.jq
      stageSandbox
    ];
    prewarm = helper "speculative-prewarm" [
      nix
      pkgs.coreutils
      pkgs.gitMinimal
      pkgs.jq
      pkgs.util-linux
    ];
    run = helper "speculative-coexec-run" [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.jq
    ];
  };
  helperPackages = lib.attrValues helpers;

  # One Lattice store per workflow, so a long prewarm never holds the store a
  # fix run needs. One process slot serializes each workflow's shell nodes.
  latticeConfig =
    workflow:
    pkgs.writeText "speculative-${workflow}-lattice.ncl" ''
      {
        data_dir = "${stateDir}/lattice/${workflow}",
        default_timeout_secs = 60,
        shell = "${pkgs.bash}/bin/sh",
        max_parallelism = 1,
      }
    '';

  serviceFor =
    {
      workflow,
      description,
      timeout,
      environment ? { },
    }:
    {
      inherit description;
      after = [ "nix-daemon.socket" ];
      # A host without the operator's checkout or a Lattice executable has
      # nothing to run; ConditionFileIsExecutable avoids failed timer runs.
      unitConfig = {
        ConditionPathIsDirectory = repo;
        ConditionFileIsExecutable = latticeExecutable;
      };
      path = helperPackages ++ [
        nix
        pkgs.bash
        pkgs.coreutils
        pkgs.gitMinimal
        pkgs.jq
        systemd
        # The setuid fusermount3 that branchfs mounts through.
        "/run/wrappers"
      ];
      environment = {
        HOME = operatorHome;
        # The user manager hosts each branchfs daemon so sandboxes outlive a run.
        XDG_RUNTIME_DIR = operatorRuntimeDir;
        DBUS_SESSION_BUS_ADDRESS = "unix:path=${operatorRuntimeDir}/bus";
        NIX_CONFIG = "min-free = 0";
        SPECULATIVE_LATTICE = latticeExecutable;
        SPECULATIVE_REPO = repo;
        SPECULATIVE_REPO_SLUG = repoSlug;
        SPECULATIVE_STATE_DIR = stateDir;
        SPECULATIVE_CARDS_DIR = cardsDir;
        SPECULATIVE_HOST = hostName;
      }
      // environment;
      serviceConfig = {
        Type = "oneshot";
        User = operator;
        Group = operatorAccount.group;
        ExecStart = lib.escapeShellArgs [
          (lib.getExe helpers.run)
          "--workflow"
          "${workflowDir}/${workflow}.ncl"
          "--config"
          "${latticeConfig workflow}"
        ];
        Slice = "agents.slice";
        Nice = 15;
        CPUSchedulingPolicy = "batch";
        IOSchedulingClass = "idle";
        MemoryHigh = "8G";
        MemoryMax = "12G";
        TimeoutStartSec = timeout;
      };
    };
in
{
  environment.etc = lib.genAttrs (map (workflow: "${workflowEtcDir}/${workflow}.ncl") workflows) (
    path: {
      source = ../../workflows/speculative + "/${baseNameOf path}";
    }
  );

  # Each stage also runs standalone, e.g. `speculative-emit-card --dry-run`.
  environment.systemPackages = helperPackages;

  systemd.services.speculative-coexec = serviceFor {
    workflow = "fix-before-you-look";
    description = "Speculative co-execution: fix host failures before the operator looks";
    timeout = "90min";
    environment = {
      SPECULATIVE_EVAL_ATTRS = "nixosConfigurations.${hostName}.config.system.build.toplevel.drvPath";
      # Keep unattended speculative diagnosis local-only by default (Qwen3.8-27B
      # on loopback). External provider egress requires explicit opt-in.
      SPECULATIVE_LLM_BACKENDS = "qwen";
      SPECULATIVE_ALLOW_PROVIDER_EGRESS = "0";
    };
  };
  systemd.timers.speculative-coexec = {
    description = "Periodic speculative fix-before-you-look probe";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "20min";
      OnUnitInactiveSec = "30min";
      RandomizedDelaySec = "2min";
    };
  };

  systemd.services.speculative-prewarm = serviceFor {
    workflow = "prewarm-closures";
    description = "Speculative co-execution: prebuild deploy closures";
    timeout = "4h";
  };
  systemd.timers.speculative-prewarm = {
    description = "Periodic deploy-closure prewarm";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "45min";
      OnUnitInactiveSec = "3h";
      RandomizedDelaySec = "10min";
    };
  };
}
