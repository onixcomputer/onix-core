# r[impl onix.radicle_ci.configuration]
# r[impl onix.radicle_ci.isolation]
{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };
  generatorPrefix = "radicle-ci-bot-";
in
{
  _class = "clan.service";
  manifest = {
    name = "radicle-ci-runner";
    description = "Least-authority exact-object Radicle CI bot, runner, and publisher";
    categories = [ "system" ];
    readme = "Non-delegate Radicle CI bot plus credentialless exact-object bounded runner";
  };

  roles.default = {
    description = "Dedicated Radicle CI bot and credentialless runner";
    interface = mkSettings.mkInterface schema.default;

    perInstance =
      { instanceName, extendSettings, ... }:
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
            settings = extendSettings (ms.mkDefaults schema.default);
            generatorName = "${generatorPrefix}${instanceName}";
            privateKeyFileName = "node-private-key";
            publicKeyFileName = "node-public-key";
            privateKeyMode = "0400";
            publicKeyMode = "0444";
            botUser = "radicle-ci-bot";
            runnerUser = "radicle-ci-runner";
            exchangeGroup = "radicle-ci-exchange";
            botState = "/var/lib/radicle-ci-bot";
            botStorage = "${botState}/storage";
            botControlSocket = "${botState}/node/control.sock";
            exchangeState = "/var/lib/radicle-ci-exchange";
            runnerState = "/var/lib/radicle-ci-runner";
            artifactState = "/var/lib/radicle-ci-artifacts";
            localStoreRoot = "${runnerState}/local-store";
            runnerCache = "${runnerState}/cache";
            hydratorHome = "${runnerState}/hydrator-home";
            botListenAddress = "127.0.0.1";
            botAlias = "aspen1-ci-bot";
            runnerPackage = pkgs.radicle-ci-runner;
            nodePackage = pkgs.radicle-node;
            policyReconciler = import ../radicle-node/policy-reconciler.nix { inherit pkgs; };
            identityFiles = config.clan.core.vars.generators.${generatorName}.files;
            privateKeyPath = identityFiles.${privateKeyFileName}.path;
            publicKeyPath = identityFiles.${publicKeyFileName}.path;
            productionSeed = "${settings.productionSeedNodeId}@${settings.productionSeedAddress}";
            acceptedPolicyBlake3 = lib.removeSuffix "\n" (builtins.readFile ./ci-policy-v1.blake3);
            acceptedCheckName = "onix/ci/v1";
            runnerTasksMax = 256;
            inputHydrationTimeout = "10m";
            stdinMaxBytes = 1;
            acceptedMaxParallelJobs = 2;
            acceptedTimeoutMs = 900000;
            productionSeedHost = builtins.head (lib.splitString ":" settings.productionSeedAddress);
            serviceStartTimeout = "2m";
            syncFetchTimeout = "30s";
            syncReplicaCount = 1;
            nodeReadinessAttempts = 60;
            nodeReadinessDelaySeconds = 1;
            serviceRestartDelay = "10s";
            timerInitialDelay = "2m";
            timerJitter = "15s";
            privateDirectoryMode = "0700";
            exchangeDirectoryMode = "2770";
            exchangeQueueNames = [
              "incoming"
              "processing"
              "outbox"
              "published"
              "rejected"
              "ledger"
              "staging"
            ];
            privateUmask = "0077";
            exchangeUmask = "0007";
            pilotSource = pkgs.fetchgit {
              name = "bounded-exec-ci-source-${settings.reviewedCommit}";
              url = "https://git.onix.computer/zG25DRmacxYQcXzZmLKj8tmgYbEG.git";
              rev = settings.reviewedCommit;
              hash = "sha256-IPhzd7+GXI2xpqcNWdWW61Lqr3j6tOQ6zpklS7Au2EE=";
            };
            botConfig = pkgs.writeText "radicle-ci-bot-config.json" (
              builtins.toJSON {
                node = {
                  alias = botAlias;
                  relay = "never";
                  seedingPolicy.default = "block";
                };
                preferredSeeds = [ productionSeed ];
                web.pinned.repositories = [ ];
              }
            );
            runnerRuntimeStorePaths = [
              runnerConfig
              runnerPackage
              pkgs.glibc
              (lib.getLib pkgs.stdenv.cc.cc)
              pkgs.stdenv.cc.cc.libgcc
            ];
            runnerRuntimeBindings = map (path: "${path}:${path}") runnerRuntimeStorePaths;
            isolatedNixConfig = pkgs.writeTextDir "nix.conf" ''
              experimental-features = nix-command flakes
              accept-flake-config = false
              trusted-users = ${runnerUser}
              sandbox = false
              system-features =
              secret-key-files =
            '';
            runnerConfig = pkgs.writeText "radicle-ci-runner-config.json" (
              builtins.toJSON {
                schema = "onix.radicle-ci-runner.v1";
                inherit (settings) rid delegates;
                reviewed_commit = settings.reviewedCommit;
                signed_refs_feature = settings.signedRefsFeature;
                production_seed = productionSeed;
                production_seed_node_id = settings.productionSeedNodeId;
                production_seed_address = settings.productionSeedAddress;
                policy_blake3 = settings.policyBlake3;
                check_name = settings.checkName;
                bot_public_key = settings.expectedBotPublicKey;
                bot_node_id = settings.expectedBotNodeId;
                bot_fingerprint = settings.expectedBotFingerprint;
                expected_locks = {
                  cargo_toml_blake3 = settings.cargoTomlBlake3;
                  cargo_lock_blake3 = settings.cargoLockBlake3;
                  flake_nix_blake3 = settings.flakeNixBlake3;
                  flake_lock_blake3 = settings.flakeLockBlake3;
                };
                command_program = "${pkgs.nix}/bin/nix";
                command_arguments = [
                  "build"
                  "--no-link"
                  "--no-update-lock-file"
                  "--option"
                  "allow-import-from-derivation"
                  "false"
                  "--option"
                  "restrict-eval"
                  "true"
                  ".#checks.x86_64-linux.cargo-test"
                ];
                allowed_input_uris = [
                  "github:NixOS/nixpkgs/61b7c44c4073f0b827768aff0049561b5110ea5a?narHash=sha256-12KrbMiWLcf8m7pCvAtZh1ZrgF85ZXDXvfR/fWTKy84%3D"
                  "github:oxalica/rust-overlay/3c38e1e1ba9c8d7030f7b5a801398ea7d8a6fdc0?narHash=sha256-OstzLWL5t7Xe14xEC6GIMJCp0PrYNTSA0El7GG2av88%3D"
                ];
                git_program = "${pkgs.gitMinimal}/bin/git";
                nix_program = "${pkgs.nix}/bin/nix";
                nix_conf_dir = isolatedNixConfig;
                tar_program = "${pkgs.gnutar}/bin/tar";
                rad_program = "${nodePackage}/bin/rad";
                ssh_program = "${pkgs.openssh}/bin/ssh";
                storage_path = botStorage;
                bot_state_path = botState;
                exchange_path = exchangeState;
                runner_state_path = runnerState;
                artifact_path = artifactState;
                local_store_root = localStoreRoot;
                limits = {
                  timeout_ms = settings.timeoutMs;
                  stdin_max_bytes = stdinMaxBytes;
                  stdout_max_bytes = settings.stdoutMaxBytes;
                  stderr_max_bytes = settings.stderrMaxBytes;
                  poll_interval_ms = settings.pollIntervalMs;
                  teardown_timeout_ms = settings.teardownTimeoutMs;
                  artifact_max_bytes = settings.artifactMaxBytes;
                  memory_max_bytes = settings.memoryMaxBytes;
                  cpu_quota_percent = settings.cpuQuotaPercent;
                  max_parallel_jobs = settings.maxParallelJobs;
                };
              }
            );
            runnerRuntimePaths = [
              runnerPackage
              runnerConfig
              isolatedNixConfig
              pkgs.bashInteractive
              pkgs.gitMinimal
              pkgs.gnutar
              pkgs.nix
              pkgs.openssh
              nodePackage
            ];
            commonHardening = {
              CapabilityBoundingSet = "";
              LockPersonality = true;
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
              RemoveIPC = true;
              RestrictNamespaces = true;
              RestrictRealtime = true;
              RestrictSUIDSGID = true;
              SystemCallArchitectures = "native";
            };
            botNetworkHardening = commonHardening // {
              InaccessiblePaths = [
                "/run/secrets"
                "/var/lib/radicle"
                "-/var/lib/harmonia"
                "/root"
                "/home"
              ];
              IPAddressDeny = "any";
              IPAddressAllow = [
                "127.0.0.0/8"
                "${productionSeedHost}/32"
              ];
              RestrictAddressFamilies = [
                "AF_INET"
                "AF_UNIX"
              ];
            };
            scannerHardening = commonHardening // {
              InaccessiblePaths = [
                "/run/secrets"
                "/var/lib/radicle"
                "-/var/lib/harmonia"
                "/root"
                "/home"
                "/etc/ssh"
              ];
              PrivateNetwork = true;
              RestrictAddressFamilies = [ "AF_UNIX" ];
              SocketBindDeny = "any";
            };
            hydratorHardening = commonHardening // {
              InaccessiblePaths = [
                "/run/secrets"
                "/var/lib/radicle"
                botState
                "-/var/lib/harmonia"
                "/root"
                "/home"
                "/etc/ssh"
              ];
              RestrictAddressFamilies = [
                "AF_INET"
                "AF_INET6"
                "AF_UNIX"
              ];
              SocketBindDeny = "any";
            };
            offlineHardening = commonHardening // {
              InaccessiblePaths = [
                "/run/secrets"
                "/var/lib/radicle"
                botState
                "-/var/lib/harmonia"
                "/root"
                "/home"
                "/etc/ssh"
                "/nix/var/nix/daemon-socket"
              ];
              PrivateNetwork = true;
              RestrictAddressFamilies = [ "AF_UNIX" ];
              SocketBindDeny = "any";
            };
            identitySetup = pkgs.writeShellApplication {
              name = "radicle-ci-identity-setup";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.openssh
                nodePackage
              ];
              text = ''
                set -eu
                install -d -m ${privateDirectoryMode} ${botState}/keys
                install -m ${privateKeyMode} "$CREDENTIALS_DIRECTORY/radicle-ci-private" ${botState}/keys/radicle
                install -m ${publicKeyMode} "$CREDENTIALS_DIRECTORY/radicle-ci-public" ${botState}/keys/radicle.pub
                install -m ${publicKeyMode} ${botConfig} ${botState}/config.json
                touch ${botState}/.gitconfig

                derived_public="$(ssh-keygen -y -f ${botState}/keys/radicle)"
                expected_public=${lib.escapeShellArg settings.expectedBotPublicKey}
                if test "$derived_public" != "$expected_public"; then
                  echo "generated CI bot private/public key pair does not match the pinned public key" >&2
                  exit 1
                fi
                fingerprint="$(printf '%s\n' "$derived_public" | ssh-keygen -lf - | cut -d ' ' -f2)"
                if test "$fingerprint" != ${lib.escapeShellArg settings.expectedBotFingerprint}; then
                  echo "generated CI bot fingerprint does not match the pinned fingerprint" >&2
                  exit 1
                fi
                node_id="$(HOME=${botState} RAD_HOME=${botState} ${nodePackage}/bin/rad self --nid)"
                if test "$node_id" != ${lib.escapeShellArg settings.expectedBotNodeId}; then
                  echo "generated CI bot node ID does not match the pinned node ID" >&2
                  exit 1
                fi
              '';
            };
            hydrateInputsCommand = pkgs.writeShellApplication {
              name = "radicle-ci-hydrate-inputs";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.nix
              ];
              text = ''
                set -eu
                install -d -m ${privateDirectoryMode} ${hydratorHome} ${runnerCache} ${localStoreRoot}
                store_uri=${lib.escapeShellArg "local?root=${localStoreRoot}"}
                ${pkgs.nix}/bin/nix \
                  --no-sandbox \
                  copy \
                  --no-check-sigs \
                  --to "$store_uri" \
                  ${lib.escapeShellArgs (map toString runnerRuntimePaths)}
                ${pkgs.nix}/bin/nix \
                  --no-sandbox \
                  flake archive \
                  --no-update-lock-file \
                  --to "$store_uri" \
                  ${pilotSource}
                exec ${pkgs.nix}/bin/nix \
                  --store "$store_uri" \
                  --no-sandbox \
                  build \
                  --no-link \
                  --no-update-lock-file \
                  ${pilotSource}#checks.x86_64-linux.cargo-test
              '';
            };
            syncCommand = pkgs.writeShellApplication {
              name = "radicle-ci-sync";
              runtimeInputs = [
                pkgs.coreutils
                nodePackage
                policyReconciler
              ];
              text = ''
                set -eu
                attempts_remaining=${toString nodeReadinessAttempts}
                while ! test -S ${lib.escapeShellArg botControlSocket}; do
                  if test "$attempts_remaining" -eq 0; then
                    echo "Radicle CI node control socket did not become ready: ${botControlSocket}" >&2
                    exit 1
                  fi
                  attempts_remaining=$((attempts_remaining - 1))
                  sleep ${toString nodeReadinessDelaySeconds}
                done
                ${policyReconciler}/bin/radicle-policy-reconciler ${nodePackage}/bin/rad ${lib.escapeShellArg settings.rid}
                ${pkgs.python3}/bin/python3 ${./seed-readiness.py} \
                  ${lib.escapeShellArg botControlSocket} ${lib.escapeShellArg productionSeed}
                ${nodePackage}/bin/rad sync \
                  --fetch \
                  --seed ${lib.escapeShellArg settings.productionSeedNodeId} \
                  --replicas ${toString syncReplicaCount} \
                  --timeout ${lib.escapeShellArg syncFetchTimeout} \
                  --signed-refs-feature-level ${lib.escapeShellArg settings.signedRefsFeature} \
                  ${lib.escapeShellArg settings.rid}
              '';
            };
          in
          {
            assertions = [
              {
                assertion = config.networking.hostName == settings.expectedHost;
                message = "radicle-ci-${instanceName}: service escaped its admitted host";
              }
              {
                assertion = settings.policyBlake3 == acceptedPolicyBlake3;
                message = "radicle-ci-${instanceName}: portable policy BLAKE3 drifted";
              }
              {
                assertion = settings.checkName == acceptedCheckName;
                message = "radicle-ci-${instanceName}: signed status check name drifted";
              }
              {
                assertion = settings.expectedBotNodeId != settings.productionSeedNodeId;
                message = "radicle-ci-${instanceName}: CI bot reused the production seed identity";
              }
              {
                assertion =
                  !(builtins.any (delegate: lib.hasSuffix settings.expectedBotNodeId delegate) settings.delegates);
                message = "radicle-ci-${instanceName}: CI bot identity is a project delegate";
              }
              {
                assertion = settings.signedRefsFeature == "parent";
                message = "radicle-ci-${instanceName}: signed-reference feature weakened";
              }
              {
                assertion = settings.maxParallelJobs <= acceptedMaxParallelJobs;
                message = "radicle-ci-${instanceName}: parallel-job bound exceeds accepted policy";
              }
              {
                assertion = settings.timeoutMs <= acceptedTimeoutMs;
                message = "radicle-ci-${instanceName}: timeout exceeds accepted policy";
              }
            ];

            clan.core.vars.generators.${generatorName} = {
              files = {
                ${privateKeyFileName} = {
                  secret = true;
                  deploy = true;
                  owner = "root";
                  group = "root";
                  mode = privateKeyMode;
                };
                ${publicKeyFileName} = {
                  secret = false;
                  deploy = true;
                  owner = "root";
                  group = "root";
                  mode = privateKeyMode;
                };
              };
              runtimeInputs = [
                pkgs.coreutils
                pkgs.openssh
              ];
              script = ''
                private_key="$out/${privateKeyFileName}"
                generated_public="$private_key.pub"
                public_key="$out/${publicKeyFileName}"
                ssh-keygen -q -t ed25519 -N "" -C "" -f "$private_key"
                cut -d ' ' -f 1-2 "$generated_public" > "$public_key"
                rm "$generated_public"
                chmod ${privateKeyMode} "$private_key"
                chmod ${publicKeyMode} "$public_key"
              '';
            };

            users.groups = {
              ${botUser} = { };
              ${runnerUser} = { };
              ${exchangeGroup} = { };
            };
            users.users = {
              ${botUser} = {
                description = "Non-delegate Radicle CI status bot";
                group = botUser;
                extraGroups = [ exchangeGroup ];
                home = botState;
                isSystemUser = true;
              };
              ${runnerUser} = {
                description = "Credentialless bounded Radicle CI runner";
                group = runnerUser;
                extraGroups = [ exchangeGroup ];
                home = runnerState;
                isSystemUser = true;
              };
            };

            systemd = {
              tmpfiles.rules = [
                "d ${botState} ${privateDirectoryMode} ${botUser} ${botUser} - -"
                "d ${exchangeState} ${exchangeDirectoryMode} ${botUser} ${exchangeGroup} - -"
                "d ${runnerState} ${privateDirectoryMode} ${runnerUser} ${runnerUser} - -"
                "d ${artifactState} ${exchangeDirectoryMode} ${runnerUser} ${exchangeGroup} - -"
              ]
              ++ builtins.map (
                name: "d ${exchangeState}/${name} ${exchangeDirectoryMode} ${botUser} ${exchangeGroup} - -"
              ) exchangeQueueNames;

              services = {
                radicle-ci-identity = {
                  description = "Verify and materialize the pinned Radicle CI bot identity";
                  wantedBy = [ "multi-user.target" ];
                  before = [ "radicle-ci-node.service" ];
                  serviceConfig = commonHardening // {
                    ExecStart = "${identitySetup}/bin/radicle-ci-identity-setup";
                    Group = botUser;
                    InaccessiblePaths = [
                      "/run/secrets"
                      "/var/lib/radicle"
                      "-/var/lib/harmonia"
                      "/home"
                    ];
                    LoadCredential = [
                      "radicle-ci-private:${privateKeyPath}"
                      "radicle-ci-public:${publicKeyPath}"
                    ];
                    PrivateNetwork = true;
                    ReadWritePaths = [ botState ];
                    RemainAfterExit = true;
                    Type = "oneshot";
                    UMask = privateUmask;
                    User = botUser;
                    WorkingDirectory = botState;
                  };
                };

                radicle-ci-node = {
                  description = "Loopback-only non-delegate Radicle CI bot node";
                  wantedBy = [ "multi-user.target" ];
                  after = [
                    "network-online.target"
                    "radicle-ci-identity.service"
                  ];
                  requires = [ "radicle-ci-identity.service" ];
                  wants = [ "network-online.target" ];
                  environment = {
                    HOME = botState;
                    RAD_HOME = botState;
                    RUST_LOG = "info";
                  };
                  path = [ pkgs.gitMinimal ];
                  serviceConfig = botNetworkHardening // {
                    ExecStart = "${nodePackage}/bin/radicle-node --force --listen ${botListenAddress}:${toString settings.botListenPort}";
                    Group = botUser;
                    ReadWritePaths = [ botState ];
                    Restart = "on-failure";
                    RestartSec = serviceRestartDelay;
                    SocketBindAllow = "tcp:${toString settings.botListenPort}";
                    SocketBindDeny = "any";
                    StateDirectory = "radicle-ci-bot";
                    StateDirectoryMode = privateDirectoryMode;
                    UMask = privateUmask;
                    User = botUser;
                    WorkingDirectory = botState;
                  };
                };

                radicle-ci-sync = {
                  description = "Synchronize only the admitted Radicle CI repository";
                  after = [ "radicle-ci-node.service" ];
                  requires = [ "radicle-ci-node.service" ];
                  unitConfig.OnSuccess = [ "radicle-ci-scan.service" ];
                  environment = {
                    HOME = botState;
                    RAD_HOME = botState;
                  };
                  path = [ pkgs.gitMinimal ];
                  serviceConfig = botNetworkHardening // {
                    ExecStart = "${syncCommand}/bin/radicle-ci-sync";
                    Group = botUser;
                    ReadWritePaths = [ botState ];
                    TimeoutStartSec = serviceStartTimeout;
                    Type = "oneshot";
                    UMask = privateUmask;
                    User = botUser;
                    WorkingDirectory = botState;
                  };
                };

                radicle-ci-scan = {
                  description = "Export exact local Radicle objects into the bounded CI spool";
                  after = [ "radicle-ci-sync.service" ];
                  unitConfig.OnSuccess = [ "radicle-ci-runner.service" ];
                  serviceConfig = scannerHardening // {
                    ExecStart = "${runnerPackage}/bin/radicle-ci-runner scan ${runnerConfig}";
                    Group = botUser;
                    ReadOnlyPaths = [
                      runnerConfig
                      botStorage
                    ];
                    ReadWritePaths = [ exchangeState ];
                    Type = "oneshot";
                    UMask = exchangeUmask;
                    User = botUser;
                    WorkingDirectory = botState;
                  };
                };

                radicle-ci-input-hydrator = {
                  description = "Hydrate the reviewed immutable CI flake inputs";
                  wantedBy = [ "multi-user.target" ];
                  after = [ "network-online.target" ];
                  wants = [ "network-online.target" ];
                  environment = {
                    HOME = hydratorHome;
                    XDG_CACHE_HOME = runnerCache;
                    NIX_CONFIG = ''
                      experimental-features = nix-command flakes
                      accept-flake-config = false
                      sandbox = false
                      system-features =
                      secret-key-files =
                    '';
                    NIX_CONF_DIR = isolatedNixConfig;
                  };
                  serviceConfig = hydratorHardening // {
                    CPUQuota = "${toString settings.cpuQuotaPercent}%";
                    ExecStart = "${hydrateInputsCommand}/bin/radicle-ci-hydrate-inputs";
                    Group = runnerUser;
                    MemoryMax = settings.memoryMaxBytes;
                    ReadOnlyPaths = [ pilotSource ];
                    ReadWritePaths = [ runnerState ];
                    RemainAfterExit = true;
                    TimeoutStartSec = inputHydrationTimeout;
                    Type = "oneshot";
                    UMask = privateUmask;
                    User = runnerUser;
                    WorkingDirectory = runnerState;
                  };
                };

                radicle-ci-runner = {
                  description = "Execute one credentialless exact-object bounded Nix job";
                  after = [
                    "radicle-ci-input-hydrator.service"
                    "radicle-ci-scan.service"
                  ];
                  requires = [ "radicle-ci-input-hydrator.service" ];
                  unitConfig.OnSuccess = [ "radicle-ci-publisher.service" ];
                  serviceConfig = offlineHardening // {
                    BindPaths = [ "${localStoreRoot}/nix/store:/nix/store" ];
                    BindReadOnlyPaths = [ "${pkgs.bashInteractive}/bin/sh:/bin/sh" ] ++ runnerRuntimeBindings;
                    CPUQuota = "${toString settings.cpuQuotaPercent}%";
                    ExecStart = "${runnerPackage}/bin/radicle-ci-runner run-next ${runnerConfig}";
                    Group = runnerUser;
                    MemoryMax = settings.memoryMaxBytes;
                    ReadWritePaths = [
                      exchangeState
                      runnerState
                      artifactState
                    ];
                    TasksMax = runnerTasksMax;
                    TemporaryFileSystem = "/bin:ro";
                    TimeoutStartSec = "${toString settings.timeoutMs}ms";
                    Type = "oneshot";
                    UMask = exchangeUmask;
                    User = runnerUser;
                    WorkingDirectory = runnerState;
                  };
                };

                radicle-ci-isolation-probe = {
                  description = "Probe the credentialless runner authority boundary";
                  serviceConfig = offlineHardening // {
                    CPUQuota = "${toString settings.cpuQuotaPercent}%";
                    ExecStart = "${runnerPackage}/bin/radicle-ci-runner probe-isolation ${runnerConfig}";
                    Group = runnerUser;
                    MemoryMax = settings.memoryMaxBytes;
                    ReadOnlyPaths = [
                      runnerConfig
                      "/nix/store"
                    ];
                    ReadWritePaths = [ runnerState ];
                    TasksMax = runnerTasksMax;
                    Type = "oneshot";
                    UMask = privateUmask;
                    User = runnerUser;
                    WorkingDirectory = runnerState;
                  };
                };

                radicle-ci-bounds-probe = {
                  description = "Probe deployed timeout and output-flood enforcement";
                  serviceConfig = offlineHardening // {
                    BindPaths = [ "${localStoreRoot}/nix/store:/nix/store" ];
                    BindReadOnlyPaths = runnerRuntimeBindings;
                    CPUQuota = "${toString settings.cpuQuotaPercent}%";
                    ExecStart = "${runnerPackage}/bin/radicle-ci-runner probe-bounds ${runnerConfig}";
                    Group = runnerUser;
                    MemoryMax = settings.memoryMaxBytes;
                    TasksMax = runnerTasksMax;
                    Type = "oneshot";
                    UMask = privateUmask;
                    User = runnerUser;
                    WorkingDirectory = runnerState;
                  };
                };

                radicle-ci-publisher = {
                  description = "Publish bounded CI status under the non-delegate bot identity";
                  after = [ "radicle-ci-runner.service" ];
                  requires = [ "radicle-ci-node.service" ];
                  environment = {
                    HOME = botState;
                    RAD_HOME = botState;
                  };
                  path = [
                    pkgs.gitMinimal
                    pkgs.openssh
                  ];
                  serviceConfig = botNetworkHardening // {
                    ExecStart = "${runnerPackage}/bin/radicle-ci-runner publish-next ${runnerConfig}";
                    Group = botUser;
                    ReadOnlyPaths = [ runnerConfig ];
                    ReadWritePaths = [
                      botState
                      exchangeState
                    ];
                    TimeoutStartSec = serviceStartTimeout;
                    Type = "oneshot";
                    UMask = exchangeUmask;
                    User = botUser;
                    WorkingDirectory = botState;
                  };
                };
              };

              timers.radicle-ci-sync = {
                description = "Periodically synchronize and scan the admitted Radicle repository";
                wantedBy = [ "timers.target" ];
                timerConfig = {
                  OnBootSec = timerInitialDelay;
                  OnCalendar = settings.scanSchedule;
                  Persistent = true;
                  RandomizedDelaySec = timerJitter;
                  Unit = "radicle-ci-sync.service";
                };
              };
            };

            services.prometheus.rules = lib.mkIf config.services.prometheus.enable [
              (builtins.toJSON {
                groups = [
                  {
                    name = "radicle-ci";
                    rules = [
                      {
                        alert = "RadicleCiUnitFailed";
                        expr = ''node_systemd_unit_state{name=~"radicle-ci-(node|sync|scan|runner|publisher)\\.service",state="failed"} == 1'';
                        for = "5m";
                        labels.severity = "critical";
                        annotations.summary = "Radicle CI unit failed on {{ $labels.instance }}";
                      }
                    ];
                  }
                ];
              })
            ];
          };
      };
  };
}
