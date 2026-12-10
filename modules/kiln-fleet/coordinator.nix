# The Kiln fleet coordinator (docs/kiln-fleet.md): `kiln-fleet run`, Kiln's
# claim authority and herdr dispatcher, on britton-desktop.
#
# Kiln runs as its own `kiln-fleet` account, apart from the agents' account,
# so dispatched agents cannot write its ledger, its verifier repositories or
# its scratch space; that separation is what Kiln's candidate capture checks.
# Kiln borrows the agents' account only to drive their herdr sessions,
# through one sudo rule for one fixed command. It fetches agent commits over
# ssh with its own key, which agent hosts accept only for git-upload-pack
# inside their Kiln worktrees, and it posts to the swarm as its own `kiln`
# account.
{
  config,
  inputs,
  lib,
  pkgs,
  utils,
  ...
}:
let
  fleet = import ./lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  swarm = import ../swarm-news/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  slurm = import ../slurm/lib.nix { inherit lib; };
  swarmClient = config.onix.swarmNews;
  generators = config.clan.core.vars.generators;
  json = pkgs.formats.json { };
  toml = pkgs.formats.toml { };

  kilnPackages = inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system};
  kilnFleet = kilnPackages.kiln-fleet;
  kilnCairn = kilnPackages.cairn;
  kilnCairnIntake = kilnPackages.kiln-cairn-intake;
  kilnImplementer = kilnPackages.kiln;
  herdrCore = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-core;
  agentAccount = config.users.users.${fleet.user};
  agentRuntimeDir = "/run/user/${toString agentAccount.uid}";
  stateDir = "/var/lib/${fleet.serviceUser}";
  stockSopsPlaceholder = "Welcome to SOPS! Edit this file as you please!";

  # hc (herdr-core) as the agents' account, with the environment their sessions use.
  # Kiln runs it from its own state directory, which that account cannot
  # enter, so start from the account's home.
  herdrAsAgents = pkgs.writeShellScript "kiln-fleet-hc-as-${fleet.user}" ''
    cd ${agentAccount.home}
    export HOME=${agentAccount.home}
    export XDG_RUNTIME_DIR=${agentRuntimeDir}
    export SSH_AUTH_SOCK=${agentRuntimeDir}/yubikey-agent/yubikey-agent.sock
    export SHELL=/run/current-system/sw/bin/fish
    export PATH=${agentAccount.home}/.local/bin:/etc/profiles/per-user/${fleet.user}/bin:/run/current-system/sw/bin
    exec ${herdrCore}/bin/hc "$@"
  '';
  herdrWrapper = pkgs.writeShellScript "kiln-fleet-hc" ''
    exec /run/wrappers/bin/sudo -n -u ${fleet.user} ${herdrAsAgents} "$@"
  '';

  # Read-only remote host resource pressure probe run as the agents' account
  # over a static allowlist of declared agent-host SSH targets.
  pressureProbeCases = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (_: target: ''
      ${lib.escapeShellArg target}) ;;
    '') fleet.sshTargets
  );
  pressureProbeAsAgents = pkgs.writeShellScript "kiln-fleet-pressure-as-${fleet.user}" ''
        set -euo pipefail
        target="''${1:-}"
        case "$target" in
        ${pressureProbeCases}
          *)
            echo "kiln-fleet-pressure: target not allowlisted: $target" >&2
            exit 64
            ;;
        esac
        export HOME=${agentAccount.home}
        export XDG_RUNTIME_DIR=${agentRuntimeDir}
        export SSH_AUTH_SOCK=${agentRuntimeDir}/yubikey-agent/yubikey-agent.sock
        exec ${lib.getExe pkgs.openssh} \
          -o BatchMode=yes \
          -o ConnectTimeout=2 \
          "$target" \
          sh -s <<'EOF'
    printf 'CPUS:%s\n' "$(nproc 2>/dev/null || echo 0)"
    printf 'LOADAVG:%s\n' "$(head -n 1 /proc/loadavg 2>/dev/null)"
    printf 'MEMINFO\n'
    grep -E '^(MemTotal|MemAvailable):' /proc/meminfo 2>/dev/null || true
    printf 'GPU\n'
    if command -v nvidia-smi >/dev/null 2>&1; then
      nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | grep -E '^[0-9]+,' || true
    fi
    EOF
  '';
  pressureProbeWrapper = pkgs.writeShellScript "kiln-fleet-pressure" ''
    exec /run/wrappers/bin/sudo -n -u ${fleet.user} ${pressureProbeAsAgents} "$@"
  '';

  # Slurm job submission and cancellation run as the agents' account (`brittonr`,
  # uniform static UID across britton-desktop, aspen3, and aspen1) rather than
  # the local dynamic `kiln-fleet` UID, so slurmd on every node resolves the job
  # user, work_dir, agent binaries, and repository checkouts identically.
  slurmWorkDir = slurm.workDir;
  slurmSbatchAsAgents = pkgs.writeShellScript "kiln-fleet-sbatch-as-${fleet.user}" ''
    set -eu
    umask 0022
    ${pkgs.coreutils}/bin/mkdir -p ${slurmWorkDir}
    cd ${slurmWorkDir}
    export HOME=${agentAccount.home}
    export USER=${fleet.user}
    export LOGNAME=${fleet.user}
    export SHELL=/run/current-system/sw/bin/fish
    export PATH=${agentAccount.home}/.local/bin:/etc/profiles/per-user/${fleet.user}/bin:/run/current-system/sw/bin
    export SLURM_CONF=${config.services.slurm.etcSlurm}/slurm.conf
    exec ${pkgs.slurm}/bin/sbatch "$@"
  '';
  slurmSbatchWrapper = pkgs.writeShellScript "kiln-fleet-sbatch" ''
    exec /run/wrappers/bin/sudo -n -u ${fleet.user} ${slurmSbatchAsAgents} "$@"
  '';

  slurmScancelAsAgents = pkgs.writeShellScript "kiln-fleet-scancel-as-${fleet.user}" ''
    set -eu
    export HOME=${agentAccount.home}
    export USER=${fleet.user}
    export SLURM_CONF=${config.services.slurm.etcSlurm}/slurm.conf
    exec ${pkgs.slurm}/bin/scancel "$@"
  '';
  slurmScancelWrapper = pkgs.writeShellScript "kiln-fleet-scancel" ''
    exec /run/wrappers/bin/sudo -n -u ${fleet.user} ${slurmScancelAsAgents} "$@"
  '';

  # git for capture: fetches agent commits with Kiln's own key.
  kilnGit = pkgs.writeShellScript "kiln-fleet-git" ''
    export GIT_SSH_COMMAND="${lib.getExe pkgs.openssh} -i ${generators.kiln-fleet-ssh.files.id_ed25519.path} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=${stateDir}/known_hosts"
    exec ${lib.getExe pkgs.git} "$@"
  '';

  # Read-only Cairn snapshot helper run as the agents' account over a static
  # allowlist of declared repository checkouts. Outputs JSON on stdout only.
  cairnReadyCases = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: spec:
      let
        policyArg =
          if (spec.cairnPolicy or null) != null then
            "if [ -f ${lib.escapeShellArg "${spec.checkout}/${spec.cairnPolicy}"} ]; then policy_args=(--policy ${lib.escapeShellArg "${spec.checkout}/${spec.cairnPolicy}"}); fi"
          else
            "";
      in
      ''
        ${lib.escapeShellArg name})
          repo_root=${lib.escapeShellArg spec.checkout}
          ${policyArg}
          ;;
      ''
    ) fleet.observedRepositories
  );
  cairnReadyAsAgents = pkgs.writeShellScript "kiln-fleet-cairn-ready-as-${fleet.user}" ''
    set -euo pipefail
    repo="''${1:-}"
    repo_root=""
    policy_args=()
    case "$repo" in
    ${cairnReadyCases}
      *)
        echo "kiln-fleet-cairn-ready: repository not allowlisted: $repo" >&2
        exit 64
        ;;
    esac
    if [ ! -d "$repo_root/.cairn/changes" ]; then
      exit 3
    fi
    exec ${kilnCairn}/bin/cairn implementation-ready --root "$repo_root" "''${policy_args[@]}"
  '';

  # Cairn lifecycle validation & scaffolding run as the agents' account (`brittonr`)
  # so walking `.cairn/` trees with user-owned evidence directories never fails with
  # `Permission denied (os error 13)` under the unprivileged `kiln-fleet` UID.
  cairnCliAsAgents = pkgs.writeShellScript "kiln-fleet-cairn-as-${fleet.user}" ''
    set -eu
    export HOME=${agentAccount.home}
    export USER=${fleet.user}
    exec ${kilnCairn}/bin/cairn "$@"
  '';
  cairnCliWrapper = pkgs.writeShellScript "kiln-fleet-cairn" ''
    exec /run/wrappers/bin/sudo -n -u ${fleet.user} ${cairnCliAsAgents} "$@"
  '';

  allEnrolledRepositories = fleet.allEnrolledRepositories;

  clusterCfg = config.onix.kilnFleet.cluster or { enable = false; };
  clusterEnabled = clusterCfg.enable or false;
  clusterKeySecretPath = generators.${fleet.clusterKeyGenerator}.files."cluster.key".path;
  clusterSortedPeerIds = lib.sort builtins.lessThan (lib.attrNames (clusterCfg.peers or { }));
  clusterSortedPeerApiIds = lib.sort builtins.lessThan (lib.attrNames (clusterCfg.peerApiUrls or { }));
  formatKeyFileArg = path: if lib.hasPrefix "%d/" path then path else utils.escapeSystemdExecArg path;
  clusterSecretsKekFile = clusterCfg.secretsKekFile or null;
  clusterSecretsKekUsesLoadCredential =
    clusterSecretsKekFile != null && !(lib.hasPrefix "%d/" clusterSecretsKekFile);
  clusterSecretsKekCliArg =
    if clusterSecretsKekFile == null then
      null
    else if clusterSecretsKekUsesLoadCredential then
      "%d/secrets-kek"
    else
      clusterSecretsKekFile;
  clusterCliExecArgs = lib.optionalString clusterEnabled (
    lib.concatStringsSep " " (
      lib.optionals (clusterSecretsKekCliArg != null) [
        "--secrets-kek-file"
        (formatKeyFileArg clusterSecretsKekCliArg)
      ]
      ++ map utils.escapeSystemdExecArg (
        [
          "--unified"
          "--cluster-node-id"
          clusterCfg.nodeId
          "--cluster-listen"
          clusterCfg.listen
        ]
        ++ lib.concatMap (peerId: [
          "--cluster-peer"
          "${peerId}=${clusterCfg.peers.${peerId}}"
        ]) clusterSortedPeerIds
        ++ lib.concatMap (peerId: [
          "--cluster-peer-api"
          "${peerId}=${clusterCfg.peerApiUrls.${peerId}}"
        ]) clusterSortedPeerApiIds
      )
      ++ [
        "--cluster-key-file"
        (formatKeyFileArg clusterCfg.keyFile)
      ]
      ++ lib.optionals ((clusterCfg.passStateDir or true) && (clusterCfg.stateDir or null) != null) (
        map utils.escapeSystemdExecArg [
          "--cluster-state-dir"
          clusterCfg.stateDir
        ]
      )
      ++ lib.optionals ((clusterCfg.tickMs or null) != null) (
        map utils.escapeSystemdExecArg [
          "--cluster-tick-ms"
          (toString clusterCfg.tickMs)
        ]
      )
      ++ lib.optionals ((clusterCfg.preferredLeader or null) != null) (
        map utils.escapeSystemdExecArg [
          "--cluster-preferred-leader"
          clusterCfg.preferredLeader
        ]
      )
      ++ lib.optional (clusterCfg.bootstrap or false) (utils.escapeSystemdExecArg "--cluster-bootstrap")
    )
  );
  # When Raft cluster mode is enabled, all 3 voters MUST run the exact same
  # Nix-pinned `kilnFleet` binary so replicated log/snapshot semantics never
  # diverge across nodes. Single-node mode keeps the hot-shipped Mantle bundle.
  kilnFleetExecBin =
    if clusterEnabled then
      lib.getExe kilnFleet
    else
      "/var/lib/kiln-mantle/bundles/kiln-fleet/current/bin/kiln-fleet";

  enrollment = json.generate "kiln-fleet-enrollment.json" {
    repositories = lib.unique (map lib.toLower allEnrolledRepositories);
    actors = fleet.enrolledActors;
  };

  slugFor = name: lib.replaceStrings [ "/" ] [ "__" ] name;

  cairnPolicyFor =
    name: spec:
    json.generate "kiln-cairn-policy-${slugFor name}.json" {
      repository = lib.toLower name;
      inherit (spec) project;
      actor = "operator";
      requested_outcome = "Observe and track Cairn changes for ${name}";
      acceptance = [
        {
          id = "cairn-verified";
          statement = "Verified against exact candidate and repository gates";
        }
      ];
      permitted_paths = [ ];
      permitted_effects = [ "write_source" ];
      verification_profile = builtins.hashString "sha256" "kiln-fleet-cairn-intake:${name}";
      budget = {
        attempts = 2;
        minutes_per_attempt = 60;
      };
      terminal_policy = "verified_pull_request";
      priority = 1;
    };

  githubIssuePolicyFor =
    name: spec:
    let
      parts = lib.splitString "/" name;
    in
    json.generate "kiln-github-policy-${slugFor name}.json" {
      repository = {
        owner = builtins.elemAt parts 0;
        repository = builtins.elemAt parts 1;
        repository_id = spec.githubId;
      };
      inherit (spec) project;
      requested_outcome = "Observe and track GitHub issues for ${name}";
      acceptance = [
        {
          id = "github-issue-verified";
          statement = "Verified against exact candidate and repository gates";
        }
      ];
      dependencies = [ ];
      permitted_paths = [ ];
      permitted_effects = [ "write_source" ];
      verification_profile = builtins.hashString "sha256" "kiln-fleet-github-poll:${name}";
      budget = {
        attempts = 2;
        minutes_per_attempt = 60;
      };
      terminal_policy = "verified_pull_request";
      priority = 1;
    };

  inventory = json.generate "kiln-fleet-inventory.json" {
    schema = "kiln.fleet-inventory.v1";
    backend = "hc";
    executable = "${herdrWrapper}";
    session = fleet.herdrSession;
    environment = {
      home = stateDir;
      path = "/run/current-system/sw/bin";
    };
    machines = map (machine: {
      label = machine;
      herdr_machine = if machine == fleet.coordinator then null else fleet.herdrMachines.${machine};
      ssh_target = fleet.sshTargets.${machine};
      worktree_root = fleet.worktreeRoot machine;
      repositories = lib.filterAttrs (_: path: path != null) (
        lib.mapAttrs (_: repository: repository.checkouts.${machine} or null) fleet.repositories
      );
      agents = fleet.agents.${machine};
    }) fleet.agentHosts;
  };

  # Kiln's own swarm account; the server enrolls it from vars like a member.
  swarmFrom = "kiln on ${fleet.coordinator} <kiln@swarm.local>";
  swarmConfigFile =
    toml.generate "kiln-fleet-swarm.toml" {
      username = "kiln";
      from = swarmFrom;
      server = swarm.serverName;
      relays = false;
      password_file = generators.${swarm.passwordGenerator "kiln"}.files.password.path;
    }
    // lib.optionalAttrs (swarm.serverEndpointId != null) { server_id = swarm.serverEndpointId; };

  # Verifier authority per repository: a Kiln-owned bare repository and
  # scratch directory, the pinned git, and the agents' UID as the worker that
  # must not own either.
  authorityFor =
    name:
    let
      slug = lib.replaceStrings [ "/" ] [ "__" ] name;
    in
    pkgs.runCommand "kiln-fleet-authority-${slug}.json" { nativeBuildInputs = [ pkgs.b3sum ]; } ''
      git_blake3=$(b3sum --no-names ${lib.getExe pkgs.git})
      cat > "$out" <<EOF
      {
        "repository": "${lib.toLower name}",
        "repository_root": "${stateDir}/repositories/${slug}.git",
        "scratch_root": "${stateDir}/scratch/${slug}",
        "git": { "path": "${lib.getExe pkgs.git}", "blake3": "$git_blake3" },
        "worker_uid": ${toString agentAccount.uid}
      }
      EOF
    '';

  # Content-addressed VerificationProfile per enrolled repository, rendered by
  # `kiln-fleet` itself so its BLAKE3 matches `VerificationProfile::identity()`
  # byte-for-byte with zero IFD.
  profileFor =
    name:
    let
      slug = lib.replaceStrings [ "/" ] [ "__" ] name;
    in
    pkgs.runCommand "kiln-verification-profile-${slug}.json" { } ''
      ${lib.getExe kilnFleet} render-verification-profile --repository ${lib.escapeShellArg (lib.toLower name)} > "$out"
    '';

  fleetConfigUnchecked = json.generate "kiln-fleet-unchecked.json" {
    schema = "kiln.fleet.v1";
    machine = fleet.coordinator;
    console_url = fleet.consoleUrl;
    listen = [
      "127.0.0.1:${toString fleet.port}"
    ];
    transport_policy = "iroh_only";
    iroh_listen = true;
    iroh_bind_addr = "${fleet.coordinatorLanAddress}:${toString fleet.irohRpcPort}";
    iroh_secret_key_path = "${stateDir}/iroh-secret.key";
    iroh_peers = fleet.irohPeers;
    inherit (fleet) peers;
    operators = [ fleet.coordinator ];
    authority_operator = fleet.user;
    tailscale = lib.getExe pkgs.tailscale;
    implementer = {
      database = "${stateDir}/implementation.sqlite";
      enrollment = "${enrollment}";
    };
    inventory = "${inventory}";
    cairn_roots = lib.mapAttrs' (
      name: spec: lib.nameValuePair (lib.toLower name) spec.checkout
    ) fleet.observedRepositories;
    cairn_executable = "${cairnCliWrapper}";
    swarm = {
      enabled = true;
      executable = lib.getExe swarmClient.irohNewsPackage;
      state_dir = "${stateDir}/swarm";
      config_file = "${swarmConfigFile}";
      group = "bots.claims";
      from = swarmFrom;
      read_limit = 500;
      no_relays = true;
      # Kiln clears the client's environment, and iroh-news refuses to run
      # without HOME.
      environment.HOME = stateDir;
    };
    decision_group = "bots.general";
    capture = {
      git = "${kilnGit}";
      tar = lib.getExe pkgs.gnutar;
      export_root = "${stateDir}/exports";
      verification_profiles = "${stateDir}/verification-profiles";
      repositories = lib.mapAttrs (name: _: {
        authority = "${authorityFor name}";
        verification_profile = "${profileFor name}";
      }) fleet.repositories;
      verify_argv = null;
      publish_argv = null;
    };
    dispatch = {
      enabled = true;
      kinds = [ "omp" ];
    };
    slurm = {
      enabled = true;
      cluster = slurm.clusterName;
      default_partition = slurm.defaultPartition;
      allowed_partitions = slurm.allowedPartitions;
      sbatch = "${slurmSbatchWrapper}";
      squeue = "${pkgs.slurm}/bin/squeue";
      scancel = "${slurmScancelWrapper}";
      sacct = "${pkgs.slurm}/bin/sacct";
      sinfo = "${pkgs.slurm}/bin/sinfo";
      work_dir = slurmWorkDir;
      max_cpus = slurm.fleetMaxCpus;
      max_memory_mb = slurm.fleetMaxMemoryMb;
      max_gpus = slurm.fleetMaxGpus;
      max_time_limit_minutes = slurm.fleetMaxTimeLimitMinutes;
      max_in_flight = slurm.fleetMaxInFlight;
    };
  };

  ciTriggersConfig = json.generate "kiln-fleet-ci-triggers.json" {
    schedulers = [
      {
        id = "kiln-main";
        rule = {
          kind = "single_branch";
          branch = "main";
        };
      }
    ];
    pollers = [
      {
        repository = "OnixResearch/kiln";
        remote = "https://github.com/OnixResearch/kiln.git";
        ref_name = "refs/heads/main";
        interval_ms = 60000;
        schedulers = [ "kiln-main" ];
      }
    ];
    work_targets = [
      {
        scheduler = "kiln-main";
        repository = "OnixResearch/kiln";
        priority = 100;
        budget_attempts = 3;
        permitted_paths = [ "crates/kiln-fleet" ];
      }
    ];
  };

  # Validate fleet.json, inventory.json, and enrollment.json at Nix build time
  # before any host can switch to a broken coordinator configuration.
  fleetConfig = pkgs.runCommand "kiln-fleet.json" { } ''
    ${lib.getExe kilnFleet} check-config \
      --config ${fleetConfigUnchecked} \
      --inventory ${inventory} \
      --enrollment ${enrollment} \
      --skip-path-existence
    cp ${fleetConfigUnchecked} "$out"
  '';

  repositorySlugs = map (lib.replaceStrings [ "/" ] [ "__" ]) (lib.attrNames fleet.repositories);

  # Operator command: admit a Cairn `implementation-ready` snapshot into the
  # fleet's ledger, as the account that owns it.
  admit = pkgs.writeShellApplication {
    name = "kiln-fleet-admit";
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        echo "kiln-fleet-admit: run as root; it admits as ${fleet.serviceUser}" >&2
        exit 2
      fi
      exec ${pkgs.util-linux}/bin/runuser -u ${fleet.serviceUser} -- \
        ${kilnPackages.kiln-cairn-intake}/bin/kiln-cairn-intake \
        --database ${stateDir}/implementation.sqlite --enrollment ${enrollment} "$@"
    '';
  };
in
{
  assertions = [
    {
      assertion = swarmClient.enable;
      message = "kiln-fleet: the coordinator mirrors to the swarm and must be a swarm-news member";
    }
    {
      assertion = swarm.serviceAccounts.kiln.machine == fleet.coordinator;
      message = "kiln-fleet: the swarm `kiln` account must live on the coordinator ${fleet.coordinator}";
    }
    {
      assertion = slurm.jobUser == fleet.user;
      message = "kiln-fleet: Slurm jobUser (${slurm.jobUser}) must match fleet.user (${fleet.user})";
    }
  ];

  # Allow kiln-fleet read-only traversal into slurmWorkDir and enrolled project
  # `.cairn/` directories on the coordinator without widening mode bits on
  # brittonr's home directory or granting write access. Also restore the ACL
  # mask after `users` activation so `chmod 0700` on home cannot silently mask
  # `u:kiln-fleet:--x` to `#effective:---`.
  systemd.tmpfiles.rules = [
    "a+ ${agentAccount.home} - - - - u:${fleet.serviceUser}:--x,m::--x"
    "a+ ${agentAccount.home}/.local - - - - u:${fleet.serviceUser}:--x"
    "a+ ${agentAccount.home}/.local/state - - - - u:${fleet.serviceUser}:--x"
    "a+ ${builtins.dirOf slurmWorkDir} - - - - u:${fleet.serviceUser}:--x"
    "a+ ${slurmWorkDir} - - - - u:${fleet.serviceUser}:r-x,d:u:${fleet.serviceUser}:r-x"
  ];

  system.activationScripts.kiln-fleet-home-acl = lib.stringAfter [ "users" ] ''
    if [ -d ${lib.escapeShellArg agentAccount.home} ]; then
      ${pkgs.acl}/bin/setfacl -m u:${fleet.serviceUser}:--x,m::--x ${lib.escapeShellArg agentAccount.home} || true
    fi
  '';

  users.users.${fleet.serviceUser} = {
    isSystemUser = true;
    group = fleet.serviceUser;
    home = stateDir;
    description = "Kiln fleet orchestration";
  };
  users.groups.${fleet.serviceUser} = { };
  environment.systemPackages = [ admit ];

  security.sudo.extraRules = [
    {
      users = [ fleet.serviceUser ];
      runAs = fleet.user;
      commands = [
        {
          command = "${herdrAsAgents}";
          options = [ "NOPASSWD" ];
        }
        {
          command = "${cairnReadyAsAgents}";
          options = [ "NOPASSWD" ];
        }
        {
          command = "${cairnCliAsAgents}";
          options = [ "NOPASSWD" ];
        }
        {
          command = "${pressureProbeAsAgents}";
          options = [ "NOPASSWD" ];
        }
        {
          command = "${slurmSbatchAsAgents}";
          options = [ "NOPASSWD" ];
        }
        {
          command = "${slurmScancelAsAgents}";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  clan.core.vars.generators = {
    # Kiln's ssh key for fetching agent commits from agent hosts.
    kiln-fleet-ssh = {
      files.id_ed25519 = {
        owner = fleet.serviceUser;
        mode = "0400";
      };
      files."id_ed25519.pub".secret = false;
      runtimeInputs = [ pkgs.openssh ];
      script = ''
        ssh-keygen -q -t ed25519 -N "" -C "kiln-fleet@${fleet.coordinator}" -f "$out/id_ed25519"
      '';
    };
    # Optional read-only GitHub PAT for polling open issues of enrolled
    # repositories into /var/lib/kiln-fleet/implementation.sqlite.
    kiln-fleet-github-token = {
      files.token = {
        owner = fleet.serviceUser;
        mode = "0400";
      };
      prompts.token = {
        description = "Read-only GitHub PAT (Issues/Metadata read) for kiln-fleet issue polling";
        type = "hidden";
        persist = true;
      };
      runtimeInputs = [ pkgs.coreutils ];
      script = ''
        tr -d '\r\n' < "$prompts/token" > "$out/token"
      '';
    };
    ${swarm.serviceIdentityGenerator "kiln"} = swarm.mkKeyGenerator {
      inherit pkgs;
      irohNews = swarmClient.irohNewsPackage;
      owner = fleet.serviceUser;
    };
    ${swarm.passwordGenerator "kiln"} = swarm.mkPasswordGenerator pkgs // {
      files.password = {
        owner = fleet.serviceUser;
        mode = "0400";
      };
    };
  };

  # Peer RPC answers exclusively over authenticated Iroh Ed25519 QUIC (UDP 9421)
  # on direct LAN (zero Tailscale dependency); HTTP (:8095) stays 127.0.0.1-only.
  networking.firewall.interfaces.${fleet.lanInterfaces.${fleet.coordinator}}.allowedUDPPorts = [
    fleet.irohRpcPort
  ];

  systemd.services.kiln-fleet = {
    description = "Kiln fleet orchestration: claim authority and herdr dispatcher";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "herdr-kiln.service"
      "munged.service"
      "slurmctld.service"
    ];
    wants = [
      "network-online.target"
      "herdr-kiln.service"
      "munged.service"
      "slurmctld.service"
    ];
    # Tailscale may finish assigning coordinatorAddress several seconds after
    # boot; never give up permanently on transient bind races.
    unitConfig.StartLimitIntervalSec = 0;
    restartTriggers = [ kilnFleet ];
    path = [
      pkgs.coreutils
      pkgs.iproute2
    ];
    environment = {
      KILN_FLEET_PRESSURE_HELPER = "${pressureProbeWrapper}";
      MALLOC_ARENA_MAX = "1";
      MALLOC_MMAP_THRESHOLD_ = "65536";
      MALLOC_TRIM_THRESHOLD_ = "131072";
      SLURM_CONF = "${config.services.slurm.etcSlurm}/slurm.conf";
    };
    serviceConfig = {
      User = fleet.serviceUser;
      Group = fleet.serviceUser;
      StateDirectory = fleet.serviceUser;
      StateDirectoryMode = "0711";
      UMask = "0077";
      ExecStartPre = pkgs.writeShellScript "kiln-fleet-prepare" ''
        set -eu
        cd ${stateDir}
        mkdir -p exports verification-profiles repositories swarm ${
          lib.concatMapStringsSep " " (slug: "scratch/${slug}") repositorySlugs
        }
        for slug in ${lib.concatStringsSep " " repositorySlugs}; do
          [ -d "repositories/$slug.git" ] || ${lib.getExe pkgs.git} init -q --bare "repositories/$slug.git"
        done
        ${lib.concatMapStringsSep "\n" (
          name:
          let
            profile = profileFor name;
          in
          ''
            profile_id="$(${lib.getExe pkgs.b3sum} --no-names ${profile})"
            ln -sfn ${profile} "verification-profiles/$profile_id.json"
          ''
        ) (lib.attrNames fleet.repositories)}
        ln -sfn ${
          generators.${swarm.serviceIdentityGenerator "kiln"}.files.secret-key.path
        } swarm/secret_key
        ln -sfn ${ciTriggersConfig} ci-triggers.json
        ${lib.optionalString (clusterEnabled && (clusterCfg.stateDir or null) != null) ''
          ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg clusterCfg.stateDir}
        ''}
        ${kilnFleetExecBin} check-config --config ${fleetConfig}
        # Wait up to 30s for the direct LAN bind address to come up.
        for _ in $(seq 1 30); do
          ${pkgs.iproute2}/bin/ip -4 addr show | ${pkgs.gnugrep}/bin/grep -Fq '${fleet.coordinatorLanAddress}/' && break
          sleep 1
        done
      '';
      ExecStart =
        "${kilnFleetExecBin} run --config ${fleetConfig}"
        + lib.optionalString clusterEnabled " ${clusterCliExecArgs}";
      KillSignal = "SIGTERM";
      TimeoutStopSec = "30s";
      Restart = if clusterEnabled then "always" else "on-failure";
      RestartSec = 5;
    }
    // lib.optionalAttrs clusterEnabled {
      LoadCredential = [
        "cluster-key:${clusterKeySecretPath}"
      ] ++ lib.optional clusterSecretsKekUsesLoadCredential "secrets-kek:${clusterSecretsKekFile}";
    };
  };

  # Periodic Cairn implementation-ready intake for enrolled observed
  # repositories into the shared /var/lib/kiln-fleet/implementation.sqlite.
  systemd.services.kiln-fleet-cairn-intake = {
    description = "Kiln Fleet Cairn snapshot intake for enrolled repositories";
    after = [ "kiln-fleet.service" ];
    wants = [ "kiln-fleet.service" ];
    serviceConfig = {
      Type = "oneshot";
      User = fleet.serviceUser;
      Group = fleet.serviceUser;
      RuntimeDirectory = "kiln-fleet-cairn-intake";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
      ExecStart = pkgs.writeShellScript "kiln-fleet-cairn-intake-run" ''
        set -uo pipefail
        seq_base="$(${pkgs.coreutils}/bin/date +%s)"
        idx=0
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (
            name: spec:
            let
              slug = slugFor name;
              policyFile = cairnPolicyFor name spec;
            in
            ''
              idx=$((idx + 1))
              snap="$RUNTIME_DIRECTORY/${slug}.json"
              if /run/wrappers/bin/sudo -n -u ${fleet.user} ${cairnReadyAsAgents} ${lib.escapeShellArg name} > "$snap" 2>"$RUNTIME_DIRECTORY/${slug}.err"; then
                if ! ${kilnCairnIntake}/bin/kiln-cairn-intake \
                  --database ${stateDir}/implementation.sqlite \
                  --enrollment ${enrollment} \
                  --policy ${policyFile} \
                  --snapshot "$snap" \
                  --sequence "$((seq_base * 100 + idx))"; then
                  echo "kiln-fleet-cairn-intake: intake skipped/failed for ${name}" >&2
                fi
              else
                rc=$?
                if [ "$rc" -ne 3 ]; then
                  echo "kiln-fleet-cairn-intake: snapshot failed for ${name} (rc=$rc): $(${pkgs.coreutils}/bin/head -c 240 "$RUNTIME_DIRECTORY/${slug}.err")" >&2
                fi
              fi
              rm -f "$snap" "$RUNTIME_DIRECTORY/${slug}.err"
            ''
          ) fleet.observedRepositories
        )}
      '';
    };
  };

  systemd.timers.kiln-fleet-cairn-intake = {
    description = "Periodically admit Cairn snapshots into Kiln Fleet";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "5min";
      Persistent = true;
    };
  };

  # Periodic GitHub issue polling for enrolled repositories with a githubId
  # into /var/lib/kiln-fleet/implementation.sqlite. Skips cleanly if the Clan
  # prompt token has not been provisioned yet.
  systemd.services.kiln-fleet-github-poll = {
    description = "Kiln Fleet GitHub issue polling for enrolled repositories";
    after = [
      "network-online.target"
      "kiln-fleet.service"
    ];
    wants = [
      "network-online.target"
      "kiln-fleet.service"
    ];
    unitConfig = {
      # Skip cleanly when the Clan GitHub PAT secret has not been generated yet
      # (instead of failing every 5 minutes with status=243/CREDENTIALS).
      ConditionPathExists = generators.kiln-fleet-github-token.files.token.path;
    };
    serviceConfig = {
      Type = "oneshot";
      User = fleet.serviceUser;
      Group = fleet.serviceUser;
      UMask = "0077";
      LoadCredential = "github-token:${generators.kiln-fleet-github-token.files.token.path}";
      ExecStartPre = pkgs.writeShellScript "kiln-fleet-github-policy-check" ''
        set -euo pipefail
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (
            name: spec:
            lib.optionalString ((spec.githubId or null) != null) ''
              ${kilnImplementer}/bin/kiln-implementer policy-check --enrollment ${enrollment} --policy ${githubIssuePolicyFor name spec} >/dev/null
            ''
          ) fleet.observedRepositories
        )}
      '';
      ExecStart = pkgs.writeShellScript "kiln-fleet-github-poll-run" ''
        set -uo pipefail
        token_file="$CREDENTIALS_DIRECTORY/github-token"
        if [ ! -s "$token_file" ]; then
          echo "kiln-fleet-github-poll: token credential empty; skipping" >&2
          exit 0
        fi
        token_val="$(${pkgs.coreutils}/bin/tr -d '\r\n' < "$token_file")"
        if [ -z "$token_val" ] || [ "$token_val" = ${lib.escapeShellArg stockSopsPlaceholder} ]; then
          echo "kiln-fleet-github-poll: Clan var kiln-fleet-github-token unset; skipping" >&2
          exit 0
        fi
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (
            name: spec:
            lib.optionalString ((spec.githubId or null) != null) ''
              if ! ${kilnImplementer}/bin/kiln-implementer poll \
                --database ${stateDir}/implementation.sqlite \
                --enrollment ${enrollment} \
                --policy ${githubIssuePolicyFor name spec} \
                --secret-file "$token_file" \
                --max-pages 10 \
                --timeout-ms 30000; then
                echo "kiln-fleet-github-poll: poll failed for ${name}" >&2
              fi
            ''
          ) fleet.observedRepositories
        )}
      '';
    };
  };

  systemd.timers.kiln-fleet-github-poll = {
    description = "Periodically poll GitHub issues into Kiln Fleet";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "3min";
      OnUnitActiveSec = "5min";
      Persistent = true;
    };
  };

  # Sync desired NixOS MachineSpec (target_rev + target_flake_ref) for each
  # fleet host so drift classification tracks real convergence instead of
  # remaining `unknown: missing machine spec`.
  systemd.services.kiln-fleet-spec-sync = {
    description = "Sync desired NixOS MachineSpec revisions into Kiln Fleet";
    wantedBy = [ "multi-user.target" ];
    after = [ "kiln-fleet.service" ];
    wants = [ "kiln-fleet.service" ];
    serviceConfig = {
      Type = "oneshot";
      User = fleet.serviceUser;
      Group = fleet.serviceUser;
      ExecStart = pkgs.writeShellScript "kiln-fleet-spec-sync" ''
        set -euo pipefail
        api="http://127.0.0.1:${toString fleet.port}"
        repo=${lib.escapeShellArg "${agentAccount.home}/git/onix-core"}

        for _ in $(${pkgs.coreutils}/bin/seq 1 15); do
          if ${pkgs.curl}/bin/curl -fsS --max-time 2 "$api/v1/health" >/dev/null 2>&1; then
            break
          fi
          ${pkgs.coreutils}/bin/sleep 1
        done

        origin_rev="$(${lib.getExe pkgs.git} -c safe.directory="$repo" -C "$repo" rev-parse --verify refs/remotes/origin/main 2>/dev/null || true)"
        head_rev="$(${lib.getExe pkgs.git} -c safe.directory="$repo" -C "$repo" rev-parse --verify HEAD 2>/dev/null || true)"
        target_rev="$origin_rev"
        if [ -z "$target_rev" ]; then
          target_rev="$head_rev"
        fi
        if [ -z "$target_rev" ]; then
          raw_rev="$(/run/current-system/sw/bin/nixos-version --json 2>/dev/null | ${pkgs.jq}/bin/jq -r '.configurationRevision // empty' || true)"
          target_rev="''${raw_rev%-dirty}"
        fi
        if [ -z "$target_rev" ]; then
          echo "kiln-fleet-spec-sync: unable to determine target_rev; skipping" >&2
          exit 0
        fi

        for host in ${lib.concatMapStringsSep " " lib.escapeShellArg fleet.agentHosts}; do
          target_ref="git+file://$repo#$host"
          synced=0
          for _attempt in $(${pkgs.coreutils}/bin/seq 1 8); do
            drift_json="$(${pkgs.curl}/bin/curl -fsS --max-time 5 "$api/v1/machines/drift" 2>/dev/null || true)"
            if [ -z "$drift_json" ]; then
              ${pkgs.coreutils}/bin/sleep 2
              continue
            fi
            cur_rev="$(${pkgs.jq}/bin/jq -r --arg h "$host" '.machines[$h].spec.target_rev // empty' <<<"$drift_json")"
            cur_ref="$(${pkgs.jq}/bin/jq -r --arg h "$host" '.machines[$h].spec.target_flake_ref // empty' <<<"$drift_json")"
            cur_gen="$(${pkgs.jq}/bin/jq -r --arg h "$host" '.machines[$h].spec.spec_generation // 0' <<<"$drift_json")"
            if [ "$cur_rev" = "$target_rev" ] && [ "$cur_ref" = "$target_ref" ]; then
              synced=1
              break
            fi
            payload="$(${pkgs.jq}/bin/jq -n \
              --arg rev "$target_rev" \
              --arg ref "$target_ref" \
              --argjson gen "$cur_gen" \
              '{ target_rev: $rev, target_flake_ref: $ref, expected_generation: $gen }')"
            if ${pkgs.curl}/bin/curl -fsS --max-time 5 \
              -X POST "$api/v1/machines/$host/spec" \
              -H "content-type: application/json" \
              --data-binary "$payload" >/dev/null 2>&1; then
              synced=1
              break
            fi
            ${pkgs.coreutils}/bin/sleep 2
          done
          if [ "$synced" -ne 1 ]; then
            echo "kiln-fleet-spec-sync: failed to sync $host after 8 attempts" >&2
            exit 1
          fi
        done
      '';
    };
  };

  systemd.timers.kiln-fleet-spec-sync = {
    description = "Periodically sync desired MachineSpec revisions into Kiln Fleet";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "25s";
      OnUnitActiveSec = "5min";
      AccuracySec = "10s";
    };
  };
}
