# Verify that the module registry in services/contracts.ncl stays in
# sync with the actual module directories in modules/.
#
# Catches two kinds of drift:
#   - Module registered in contracts.ncl but no directory exists
#   - Module directory exists (and is in modules/default.nix) but not
#     registered in contracts.ncl
#
# Note: borgbackup-extras and matrix-synapse-cf are plain NixOS modules
# loaded via extraModules, not clan perInstance service definitions.
# They are intentionally absent from the registry.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  plugins = self.packages.x86_64-linux.wasm-plugins;
  wasm = import ../lib/wasm.nix { inherit plugins; };
  upmpdcliCredentialCheck =
    let
      schema = self.lib.moduleSchemas.upmpdcli;
      service = (import ../modules/upmpdcli { inherit schema; }) { inherit lib; };
      resolve =
        defaults:
        (lib.evalModules {
          modules = [
            { options.settings = lib.mkOption { type = lib.types.submodule service.roles.server.interface; }; }
            { settings = defaults; }
            { settings.mpdPasswordFile = "/run/secrets/upmpdcli-fixture"; }
          ];
        }).config.settings;
      node =
        (import "${pkgs.path}/nixos/lib/eval-config.nix" {
          inherit pkgs;
          system = pkgs.stdenv.hostPlatform.system;
          modules = [
            (service.roles.server.perInstance { extendSettings = resolve; }).nixosModule
            {
              system.stateVersion = "26.05";
              services.mpd.enable = true;
            }
          ];
        }).config;
      prepareConfig = pkgs.writeShellScript "upmpdcli-prepare-fixture" node.systemd.services.upmpdcli.preStart;
    in
    pkgs.runCommand "upmpdcli-mpd-credentials"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        python - ${prepareConfig} <<'PY'
        import os
        import stat
        import subprocess
        import sys
        from pathlib import Path

        root = Path(os.environ["TMPDIR"])
        credentials = root / "credentials"
        runtime = root / "runtime"
        credentials.mkdir(mode=0o700)
        runtime.mkdir(mode=0o700)
        password = b"fixture-'\"-$()-`-\\-password"
        credential = credentials / "mpd-password"
        credential.write_bytes(password)
        credential.chmod(0o600)
        environment = os.environ | {
            "CREDENTIALS_DIRECTORY": str(credentials),
            "RUNTIME_DIRECTORY": str(runtime),
        }
        prepared = subprocess.run(
            [sys.argv[1]], env=environment, check=True, capture_output=True
        )
        configuration = runtime / "upmpdcli.conf"
        assert stat.S_IMODE(configuration.stat().st_mode) == 0o600
        password_lines = [
            line for line in configuration.read_bytes().splitlines()
            if line.startswith(b"mpdpassword = ")
        ]
        assert password_lines == [b"mpdpassword = " + password]
        assert password not in prepared.stdout + prepared.stderr

        credential.unlink()
        missing = subprocess.run([sys.argv[1]], env=environment, capture_output=True)
        assert missing.returncode != 0
        assert password not in missing.stdout + missing.stderr
        print("Private runtime MPD configuration and missing-credential rejection passed")
        PY
        touch "$out"
      '';

  moduleLists = wasm.evalNickelFile ../inventory/services/module-lists.ncl;
  llamacppServerValidation = wasm.evalNickelFile ../inventory/services/fixtures/llamacpp-server-validation.ncl;
  sglangDiffusionValidation = wasm.evalNickelFile ../inventory/services/fixtures/sglang-diffusion-validation.ncl;
  ttInferenceServerValidation = wasm.evalNickelFile ../inventory/services/fixtures/tt-inference-server-validation.ncl;
  rustfsValidation = wasm.evalNickelFile ../inventory/services/fixtures/rustfs-validation.ncl;
  rustfsTopologyTests = import ../modules/rustfs/topology-tests.nix { inherit lib; };
  rustfsBackupSettingsTests = import ../modules/rustfs/backup-settings-tests.nix { inherit lib; };
  rustfsBucketPolicyTests = import ../lib/rustfs-bucket-policy-tests.nix { inherit lib; };
  celldValidation = wasm.evalNickelFile ../inventory/services/fixtures/celld-validation.ncl;
  celldSettingsTests = import ../modules/celld/settings-tests.nix { inherit lib; };
  bookshelfValidation = wasm.evalNickelFile ../inventory/services/fixtures/bookshelf-validation.ncl;
  bookshelfSettingsTests = import ../modules/bookshelf/settings-tests.nix { inherit lib; };
  calibreSettingsTests = import ../modules/calibre-server/settings-tests.nix { inherit lib; };
  kacheRustfsValidation = wasm.evalNickelFile ../inventory/services/fixtures/kache-rustfs-validation.ncl;
  kacheRustfsSettingsTests = import ../modules/kache-rustfs/settings-tests.nix { inherit lib; };
  niks3Validation = wasm.evalNickelFile ../inventory/services/fixtures/niks3-validation.ncl;
  niks3SettingsTests = import ../modules/niks3/settings-tests.nix { inherit lib; };
  llmAgentsValidation = wasm.evalNickelFile ../inventory/services/fixtures/llm-agents-validation.ncl;

  # Modules registered in contracts.ncl (clan perInstance services only)
  registeredModules = lib.sort lib.lessThan moduleLists.selfModules;

  # Module directories on disk that are clan perInstance services
  # (i.e., listed in modules/default.nix).
  moduleDefs = import ../modules { inherit (self) inputs; };
  diskModules = lib.sort lib.lessThan (lib.attrNames moduleDefs);

  inRegistryNoDisk = lib.subtractLists diskModules registeredModules;
  onDiskNoRegistry = lib.subtractLists registeredModules diskModules;

  # Modules missing schema.ncl files
  modulesWithoutSchema = builtins.filter (
    name: !builtins.pathExists (self + "/modules/${name}/schema.ncl")
  ) diskModules;

  llamacppPositiveErrors = llamacppServerValidation.positive;
  llamacppNegativeErrors = llamacppServerValidation.negative;
  expectedLlamacppNegativeFields = [
    "backend"
    "modelSha256"
    "extraModelSha256"
    "multimodalProjectorFile"
    "multimodalProjectorSha256"
    "huggingFaceTokenRequired"
    "metaliumDeviceId"
    "metaliumInspectorPort"
    "metaliumTrace"
    "generationThreads"
    "batchThreads"
    "flashAttention"
  ];
  missingLlamacppNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) llamacppNegativeErrors)
  ) expectedLlamacppNegativeFields;

  sglangPositiveErrors = sglangDiffusionValidation.positive;
  sglangNegativeErrors = sglangDiffusionValidation.negative;
  expectedSglangNegativeFields = [
    "port"
    "numGpus"
    "gpuPassthrough"
    "environmentFiles"
  ];
  missingSglangNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) sglangNegativeErrors)
  ) expectedSglangNegativeFields;

  ttInferenceServerPositiveErrors = ttInferenceServerValidation.positive;
  ttInferenceServerNegativeErrors = ttInferenceServerValidation.negative;
  expectedTtInferenceServerNegativeFields = [
    "image"
    "model"
    "device"
    "physicalDeviceId"
    "host"
    "port"
    "cacheUid"
    "cacheGid"
    "enableTraceCapture"
    "autoStart"
    "extraArgs"
  ];
  missingTtInferenceServerNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) ttInferenceServerNegativeErrors)
  ) expectedTtInferenceServerNegativeFields;

  rustfsPositiveErrors = rustfsValidation.positive ++ rustfsValidation.backup_positive;
  rustfsNegativeErrors = rustfsValidation.negative ++ rustfsValidation.backup_negative;
  expectedRustfsNegativeFields = [
    "mode"
    "serviceName"
    "dataDir"
    "bindAddress"
    "apiPort"
    "consolePort"
    "enableConsole"
    "openFirewall"
    "firewallInterface"
    "clusterEndpoints"
    "topologyWaitMode"
    "topologyWaitTimeoutSeconds"
    "cpuWeight"
    "ioWeight"
    "nice"
    "oomScoreAdjust"
    "sourceEndpoint"
    "buckets"
    "targetDir"
    "schedule"
    "retentionDays"
    "adminGenerator"
    "restoreProbeBucket"
  ];
  missingRustfsNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) rustfsNegativeErrors)
  ) expectedRustfsNegativeFields;
  rustfsTopologyPositiveErrors = rustfsTopologyTests.positiveErrors;
  rustfsTopologyMissingNegativeCases = rustfsTopologyTests.missingNegativeCases;
  rustfsTopologyNegativeErrors = rustfsTopologyTests.negativeErrors;
  rustfsBackupPositiveErrors = rustfsBackupSettingsTests.positiveErrors;
  rustfsBackupMissingNegativeCases = rustfsBackupSettingsTests.missingNegativeCases;
  rustfsClusterMachines = [
    "aspen1"
    "aspen3"
    "britton-desktop"
  ];
  rustfsMissingNetlinkMachines = builtins.filter (
    machine:
    !(builtins.elem "AF_NETLINK"
      self.nixosConfigurations.${machine}.config.systemd.services.rustfs.serviceConfig.RestrictAddressFamilies
    )
  ) rustfsClusterMachines;
  rustfsBackupTargetDir = "/datapool/rustfs-authority-backup";
  rustfsBackupServiceName = "rustfs-authority-backup-rustfs-cluster";
  rustfsRestoreServiceName = "rustfs-authority-restore-probe-rustfs-cluster";
  rustfsDesktopConfig = self.nixosConfigurations.britton-desktop.config;
  rustfsBackupService = rustfsDesktopConfig.systemd.services.${rustfsBackupServiceName};
  rustfsRestoreService = rustfsDesktopConfig.systemd.services.${rustfsRestoreServiceName};
  rustfsBackupGeneratedValid =
    builtins.hasAttr rustfsBackupServiceName rustfsDesktopConfig.systemd.services
    && builtins.hasAttr rustfsRestoreServiceName rustfsDesktopConfig.systemd.services
    && builtins.hasAttr rustfsBackupServiceName rustfsDesktopConfig.systemd.timers
    && builtins.elem rustfsBackupTargetDir rustfsBackupService.unitConfig.RequiresMountsFor
    && builtins.elem rustfsBackupTargetDir rustfsRestoreService.unitConfig.RequiresMountsFor
    && rustfsRestoreService.serviceConfig.ReadOnlyPaths == [ rustfsBackupTargetDir ];

  celldPositiveErrors = celldValidation.positive;
  celldNegativeErrors = celldValidation.negative;
  expectedCelldNegativeFields = [
    "runtimeName"
    "stateDir"
    "bindAddress"
    "storageEndpoint"
    "bucketName"
    "region"
    "accessKeyId"
    "publisherUser"
    "publicPort"
    "internalPort"
    "stripTrailingSlashProxy"
    "backendAddress"
    "backendPort"
    "openFirewall"
    "firewallInterface"
    "provisionStorage"
    "rustfsAdminGenerator"
    "deployCounter"
    "leaseTtlMilliseconds"
    "restartDelaySeconds"
    "shutdownDrainMilliseconds"
  ];
  missingCelldNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) celldNegativeErrors)
  ) expectedCelldNegativeFields;
  celldSettingsPositiveErrors = celldSettingsTests.positiveErrors;
  celldSettingsMissingNegativeCases = celldSettingsTests.missingNegativeCases;
  celldSettingsNegativeErrors = celldSettingsTests.negativeErrors;
  celldPublicPort = 39200;
  celldInternalPort = 39201;
  celldClusterMachines = [
    "aspen1"
    "aspen3"
    "britton-desktop"
  ];
  celldProvisionerMachines = builtins.filter (
    machine:
    builtins.hasAttr "celld-storage-provision"
      self.nixosConfigurations.${machine}.config.systemd.services
  ) celldClusterMachines;
  celldMissingServices = builtins.filter (
    machine: !(builtins.hasAttr "celld" self.nixosConfigurations.${machine}.config.systemd.services)
  ) celldClusterMachines;
  celldExpectedStorageEndpoints = {
    aspen1 = "http://100.100.103.95:39000";
    aspen3 = "http://100.108.13.4:39000";
    britton-desktop = "http://100.110.43.11:39000";
  };
  celldStorageEndpointMismatches = builtins.filter (
    machine:
    self.nixosConfigurations.${machine}.config.systemd.services.celld.environment.S3_ENDPOINT
    != celldExpectedStorageEndpoints.${machine}
  ) celldClusterMachines;
  celldTailnetFirewallMismatches = builtins.filter (
    machine:
    let
      firewall = self.nixosConfigurations.${machine}.config.networking.firewall;
      tailnetPorts = firewall.interfaces.tailscale0.allowedTCPPorts;
      globalPorts = firewall.allowedTCPPorts;
      requiredPorts = [
        celldPublicPort
        celldInternalPort
      ];
    in
    !(lib.all (port: builtins.elem port tailnetPorts) requiredPorts)
    || lib.any (port: builtins.elem port globalPorts) requiredPorts
  ) celldClusterMachines;
  celldDesktopClockProviderValid =
    self.nixosConfigurations.britton-desktop.config.services.chrony.enable
    && !self.nixosConfigurations.britton-desktop.config.services.timesyncd.enable;

  siteCelldPublicPort = 32110;
  siteCelldInternalPort = 32111;
  siteCelldBackendPort = 32112;
  siteCelldPortsAvoidEphemeralRange =
    siteCelldPublicPort < 32768 && siteCelldInternalPort < 32768 && siteCelldBackendPort < 32768;
  siteCelldServiceName = "celld-site";
  siteCelldIngressServiceName = "celld-site-ingress";
  siteCelldProvisionServiceName = "celld-site-storage-provision";
  siteCelldBucketUri = "s3://onix-site-celld";
  siteCelldMachines = [
    "aspen3"
    "britton-desktop"
  ];
  siteCelldProvisionerMachines = builtins.filter (
    machine:
    builtins.hasAttr siteCelldProvisionServiceName
      self.nixosConfigurations.${machine}.config.systemd.services
  ) siteCelldMachines;
  siteCelldMissingServices = builtins.filter (
    machine:
    !(builtins.hasAttr siteCelldServiceName self.nixosConfigurations.${machine}.config.systemd.services)
  ) siteCelldMachines;
  siteCelldMissingIngressServices = builtins.filter (
    machine:
    !(builtins.hasAttr siteCelldIngressServiceName
      self.nixosConfigurations.${machine}.config.systemd.services
    )
  ) siteCelldMachines;
  siteCelldExpectedBackendListeners = {
    aspen3 = "127.0.0.1:${toString siteCelldBackendPort}";
    britton-desktop = "127.0.0.1:${toString siteCelldBackendPort}";
  };
  siteCelldBackendListenerMismatches = builtins.filter (
    machine:
    self.nixosConfigurations.${machine}.config.systemd.services.${siteCelldServiceName}.environment.CELLD_ADDR
    != siteCelldExpectedBackendListeners.${machine}
  ) siteCelldMachines;
  siteCelldExpectedStorageEndpoints = {
    aspen3 = "http://100.108.13.4:39000";
    britton-desktop = "http://100.110.43.11:39000";
  };
  siteCelldStorageEndpointMismatches = builtins.filter (
    machine:
    self.nixosConfigurations.${machine}.config.systemd.services.${siteCelldServiceName}.environment.S3_ENDPOINT
    != siteCelldExpectedStorageEndpoints.${machine}
  ) siteCelldMachines;
  siteCelldBucketMismatches = builtins.filter (
    machine:
    self.nixosConfigurations.${machine}.config.systemd.services.${siteCelldServiceName}.environment.CELLD_BUCKET
    != siteCelldBucketUri
  ) siteCelldMachines;
  siteCelldIsolationMismatches = builtins.filter (
    machine:
    let
      services = self.nixosConfigurations.${machine}.config.systemd.services;
      labService = services.celld;
      siteService = services.${siteCelldServiceName};
    in
    labService.serviceConfig.User == siteService.serviceConfig.User
    || labService.serviceConfig.WorkingDirectory == siteService.serviceConfig.WorkingDirectory
    || labService.environment.CELLD_BUCKET == siteService.environment.CELLD_BUCKET
  ) siteCelldMachines;
  siteCelldTailnetFirewallMismatches = builtins.filter (
    machine:
    let
      firewall = self.nixosConfigurations.${machine}.config.networking.firewall;
      requiredPorts = [
        siteCelldPublicPort
        siteCelldInternalPort
      ];
    in
    !(lib.all (port: builtins.elem port firewall.interfaces.tailscale0.allowedTCPPorts) requiredPorts)
    || builtins.elem siteCelldBackendPort firewall.interfaces.tailscale0.allowedTCPPorts
    || lib.any (port: builtins.elem port firewall.allowedTCPPorts) (
      requiredPorts ++ [ siteCelldBackendPort ]
    )
  ) siteCelldMachines;
  siteCelldPublisherCredential =
    self.nixosConfigurations.britton-desktop.config.clan.core.vars.generators.celld-site-celld.files."publisher-aws-env";
  siteCelldPublisherCredentialValid =
    siteCelldPublisherCredential.secret
    && siteCelldPublisherCredential.deploy
    && siteCelldPublisherCredential.owner == "brittonr"
    && siteCelldPublisherCredential.group == siteCelldServiceName
    && siteCelldPublisherCredential.mode == "0400";
  celldLabPublisherCredentialAbsent =
    !(builtins.hasAttr "publisher-aws-env" self.nixosConfigurations.britton-desktop.config.clan.core.vars.generators.celld-celld-lab.files);

  bookshelfPositiveErrors = bookshelfValidation.positive;
  bookshelfNegativeErrors = bookshelfValidation.negative;
  expectedBookshelfNegativeFields = [
    "sourceDir"
    "libraryDir"
    "bindAddress"
    "port"
    "siteUrl"
    "readOnly"
    "openFirewall"
    "firewallInterface"
    "restartDelaySeconds"
    "intakeEnable"
    "intakePort"
    "intakeMaxMegabytes"
    "intakeCalibreUrl"
    "intakeCalibreLibraryId"
    "intakeCalibreSourceAddress"
  ];
  missingBookshelfNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) bookshelfNegativeErrors)
  ) expectedBookshelfNegativeFields;
  bookshelfSettingsPositiveErrors = bookshelfSettingsTests.positiveErrors;
  bookshelfSettingsMissingNegativeCases = bookshelfSettingsTests.missingNegativeCases;
  bookshelfSettingsNegativeErrors = bookshelfSettingsTests.negativeErrors;
  bookshelfPort = 39300;
  bookshelfAddress = "100.110.43.11";
  bookshelfLibraryDirectory = "/datapool/bookshelf/library";
  bookshelfSourceDirectory = "/datapool/bookshelf/source";
  bookshelfRuntimeDirectory = "bookshelf";
  bookshelfRuntimeRoot = "/run/${bookshelfRuntimeDirectory}";
  bookshelfDesktopConfig = self.nixosConfigurations.britton-desktop.config;
  bookshelfService = bookshelfDesktopConfig.systemd.services.bookshelf;
  bookshelfPublishServicePresent = builtins.hasAttr "bookshelf-publish" bookshelfDesktopConfig.systemd.services;
  bookshelfImportTools = builtins.filter (
    package: lib.getName package == "bookshelf-import"
  ) bookshelfDesktopConfig.environment.systemPackages;
  bookshelfImportToolPresent = builtins.length bookshelfImportTools == 1;
  bookshelfFetchTools = builtins.filter (
    package: lib.getName package == "bookshelf-fetch"
  ) bookshelfDesktopConfig.environment.systemPackages;
  bookshelfFetchToolPresent = builtins.length bookshelfFetchTools == 1;
  bookshelfEnvironmentValid =
    bookshelfService.environment.BOOKSHELF_PROVIDER == "fs"
    && bookshelfService.environment.BOOKSHELF_DIRECTORY == bookshelfLibraryDirectory
    && bookshelfService.environment.HOSTNAME == bookshelfAddress
    && bookshelfService.environment.PORT == toString bookshelfPort;
  bookshelfSandboxValid =
    bookshelfService.serviceConfig.User == "bookshelf"
    && bookshelfService.serviceConfig.Group == "bookshelf"
    && bookshelfService.serviceConfig.ProtectSystem == "strict"
    && bookshelfService.serviceConfig.RuntimeDirectory == bookshelfRuntimeDirectory
    && bookshelfService.serviceConfig.WorkingDirectory == bookshelfRuntimeRoot
    && builtins.elem bookshelfLibraryDirectory bookshelfService.serviceConfig.ReadWritePaths;
  bookshelfTailnetFirewallValid =
    builtins.elem bookshelfPort bookshelfDesktopConfig.networking.firewall.interfaces.tailscale0.allowedTCPPorts
    && !(builtins.elem bookshelfPort bookshelfDesktopConfig.networking.firewall.allowedTCPPorts);
  bookshelfPrivateDirectoriesValid =
    builtins.elem "d ${bookshelfSourceDirectory} 0700 bookshelf bookshelf -" bookshelfDesktopConfig.systemd.tmpfiles.rules
    && builtins.elem "d ${bookshelfLibraryDirectory} 0700 bookshelf bookshelf -" bookshelfDesktopConfig.systemd.tmpfiles.rules;
  bookshelfIntakePort = 39301;
  bookshelfIntakeTrustedSource = "127.0.0.2";
  bookshelfSyncCache = "/var/cache/bookshelf-sync";
  bookshelfSyncLock = "${bookshelfSyncCache}/publish.lock";
  bookshelfDesktopServices = bookshelfDesktopConfig.systemd.services;
  bookshelfIntakePresent = builtins.hasAttr "bookshelf-intake" bookshelfDesktopServices;
  bookshelfIntakeService = bookshelfDesktopServices.bookshelf-intake;
  bookshelfIntakeEnvironmentValid =
    bookshelfIntakePresent
    && bookshelfIntakeService.environment.BOOKSHELF_INTAKE_BIND == bookshelfAddress
    && bookshelfIntakeService.environment.BOOKSHELF_INTAKE_PORT == toString bookshelfIntakePort
    && bookshelfIntakeService.environment.BOOKSHELF_SOURCE_DIR == bookshelfSourceDirectory
    && bookshelfIntakeService.environment.BOOKSHELF_LIBRARY_DIR == bookshelfLibraryDirectory
    && bookshelfIntakeService.environment.BOOKSHELF_SYNC_LOCK == bookshelfSyncLock
    && bookshelfIntakeService.environment.CALIBRE_SOURCE_ADDRESS == bookshelfIntakeTrustedSource;
  bookshelfIntakeSandboxValid =
    bookshelfIntakePresent
    && bookshelfIntakeService.serviceConfig.User == "bookshelf"
    && bookshelfIntakeService.serviceConfig.ProtectSystem == "strict"
    && bookshelfIntakeService.serviceConfig.CapabilityBoundingSet == ""
    &&
      lib.sort lib.lessThan bookshelfIntakeService.serviceConfig.ReadWritePaths == lib.sort lib.lessThan [
        bookshelfSourceDirectory
        bookshelfLibraryDirectory
        bookshelfSyncCache
      ];
  bookshelfIntakeFirewallValid =
    builtins.elem bookshelfIntakePort bookshelfDesktopConfig.networking.firewall.interfaces.tailscale0.allowedTCPPorts
    && !(builtins.elem bookshelfIntakePort bookshelfDesktopConfig.networking.firewall.allowedTCPPorts);
  bookshelfPublishLocked = lib.hasInfix "/bin/flock ${bookshelfSyncLock} " bookshelfDesktopServices.bookshelf-publish.serviceConfig.ExecStart;
  calibreExecStart = bookshelfDesktopServices.calibre-server.serviceConfig.ExecStart;
  calibreWriteBoundaryValid =
    lib.hasInfix "--trusted-ips ${bookshelfIntakeTrustedSource}" calibreExecStart
    && !(lib.hasInfix "127.0.0.1" calibreExecStart)
    && !(lib.hasInfix "--enable-local-write" calibreExecStart);

  kacheRustfsPositiveErrors = kacheRustfsValidation.positive;
  kacheRustfsNegativeErrors = kacheRustfsValidation.negative;
  expectedKacheRustfsNegativeFields = [
    "cacheDir"
    "cacheMaxSize"
    "serviceUser"
    "storageEndpoint"
    "bucketName"
    "region"
    "prefix"
    "accessKeyId"
    "provisionStorage"
    "rustfsAdminGenerator"
    "restartDelaySeconds"
  ];
  missingKacheRustfsNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) kacheRustfsNegativeErrors)
  ) expectedKacheRustfsNegativeFields;
  kacheRustfsSemanticPositiveErrors = kacheRustfsSettingsTests.positiveErrors;
  kacheRustfsMissingNegativeCases = kacheRustfsSettingsTests.missingNegativeCases;

  niks3PositiveErrors = niks3Validation.server_positive ++ niks3Validation.uploader_positive;
  niks3NegativeErrors = niks3Validation.server_negative ++ niks3Validation.uploader_negative;
  expectedNiks3NegativeFields = [
    "bindAddress"
    "port"
    "storageEndpoint"
    "storageServiceName"
    "bucketName"
    "region"
    "accessKeyId"
    "provisionStorage"
    "rustfsAdminGenerator"
    "openFirewall"
    "firewallInterface"
    "gcOlderThan"
    "gcFailedUploadsOlderThan"
    "gcSchedule"
    "maxNarSize"
    "metadataBackupEnabled"
    "metadataBackupEndpoint"
    "metadataBackupBucket"
    "metadataBackupAccessKeyId"
    "metadataBackupAdminGenerator"
    "metadataBackupDirectory"
    "metadataBackupSchedule"
    "serverUrl"
    "automaticUploads"
    "maintenanceMarker"
    "maintenanceGuardUrls"
    "batchSize"
    "idleExitTimeoutSeconds"
    "maxConcurrentUploads"
    "verifyS3Integrity"
  ];
  missingNiks3NegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) niks3NegativeErrors)
  ) expectedNiks3NegativeFields;
  niks3SemanticPositiveErrors = niks3SettingsTests.positiveErrors;
  niks3MissingNegativeCases = niks3SettingsTests.missingNegativeCases;

  # Contract validation for the llm-agents `packages` setting.
  llmAgentsPositiveErrors = llmAgentsValidation.role_positive;
  llmAgentsNegativeErrors = llmAgentsValidation.role_negative;
  expectedLlmAgentsNegativeFields = [
    "packages"
  ];
  missingLlmAgentsNegativeFields = builtins.filter (
    field: !(lib.any (error: lib.hasInfix field error) llmAgentsNegativeErrors)
  ) expectedLlmAgentsNegativeFields;

  kacheRustfsMachines = [
    "aspen1"
    "aspen3"
    "britton-desktop"
  ];
  kacheRustfsSystemConfigPath = "/etc/kache-rustfs/config.toml";
  kacheRustfsExpected = {
    aspen1 = {
      cacheDir = "/var/cache/kache-nix/user-brittonr";
      endpoint = "http://100.100.103.95:39000";
    };
    aspen3 = {
      cacheDir = "/var/cache/kache-nix/user-brittonr";
      endpoint = "http://100.100.103.95:39000";
    };
    britton-desktop = {
      cacheDir = "/var/cache/kache-nix/user-brittonr";
      endpoint = "http://100.110.43.11:39000";
    };
  };
  kacheRustfsFleetErrors =
    nodes:
    let
      machineNames = map (node: node.machine) nodes;
      missingMachines = builtins.filter (
        machine: !(builtins.elem machine machineNames)
      ) kacheRustfsMachines;
      extraMachines = builtins.filter (
        machine: !(builtins.elem machine kacheRustfsMachines)
      ) machineNames;
      provisioners = builtins.filter (node: node.provisions) nodes;
    in
    lib.optional (missingMachines != [ ]) "Kache fleet is missing required machines"
    ++ lib.optional (extraMachines != [ ]) "Kache fleet contains unexpected machines"
    ++ lib.optional (
      builtins.length provisioners != 1
    ) "Kache fleet must contain exactly one storage provisioner";
  kacheRustfsPositiveFleetErrors = kacheRustfsFleetErrors [
    {
      machine = "aspen1";
      provisions = false;
    }
    {
      machine = "aspen3";
      provisions = false;
    }
    {
      machine = "britton-desktop";
      provisions = true;
    }
  ];
  kacheRustfsMissingMachineErrors = kacheRustfsFleetErrors [
    {
      machine = "aspen1";
      provisions = false;
    }
    {
      machine = "britton-desktop";
      provisions = true;
    }
  ];
  kacheRustfsMultipleProvisionerErrors = kacheRustfsFleetErrors [
    {
      machine = "aspen1";
      provisions = true;
    }
    {
      machine = "aspen3";
      provisions = false;
    }
    {
      machine = "britton-desktop";
      provisions = true;
    }
  ];
  kacheRustfsProvisioners = builtins.filter (
    machine:
    builtins.hasAttr "kache-rustfs-storage-provision"
      self.nixosConfigurations.${machine}.config.systemd.services
  ) kacheRustfsMachines;
  kacheRustfsMismatches = builtins.filter (
    machine:
    let
      machineConfig = self.nixosConfigurations.${machine}.config;
      expected = kacheRustfsExpected.${machine};
      service = machineConfig.systemd.services.kache-rustfs;
      credentialGenerator = machineConfig.clan.core.vars.generators.kache-rustfs-kache-remote;
      credential = credentialGenerator.files."aws-env";
      homeConfig = machineConfig.home-manager.users.brittonr;
      generatedConfig = builtins.readFile machineConfig.environment.etc."kache-rustfs/config.toml".source;
      syncTools = builtins.filter (
        package: lib.getName package == "kache-rustfs-sync"
      ) machineConfig.environment.systemPackages;
    in
    service.serviceConfig.User != "brittonr"
    || service.serviceConfig.ProtectSystem != "strict"
    || service.serviceConfig.Restart != "always"
    || !(lib.hasInfix "daemon stop" (toString service.serviceConfig.ExecStartPre))
    || service.environment.KACHE_CONFIG != kacheRustfsSystemConfigPath
    || service.environment.KACHE_CACHE_DIR != expected.cacheDir
    || service.environment.KACHE_LOCAL_ONLY != "0"
    || !credentialGenerator.share
    || credential.owner != "brittonr"
    || credential.mode != "0400"
    || builtins.length syncTools != 1
    || !(lib.hasInfix "local_store = \"${expected.cacheDir}\"" generatedConfig)
    || !(lib.hasInfix "local_max_size = \"32GiB\"" generatedConfig)
    || !(lib.hasInfix "prefetch_enabled = false" generatedConfig)
    || !(lib.hasInfix "endpoint = \"${expected.endpoint}\"" generatedConfig)
    || homeConfig.home.sessionVariables.KACHE_CONFIG != kacheRustfsSystemConfigPath
    || !(builtins.hasAttr ".cargo/config.toml" homeConfig.home.file)
    || builtins.hasAttr "kache" homeConfig.systemd.user.services
  ) kacheRustfsMachines;
  kacheRustfsGeneratedValid =
    kacheRustfsPositiveFleetErrors == [ ]
    && lib.any (error: lib.hasInfix "missing required machines" error) kacheRustfsMissingMachineErrors
    && lib.any (
      error: lib.hasInfix "exactly one storage provisioner" error
    ) kacheRustfsMultipleProvisionerErrors
    && kacheRustfsProvisioners == [ "britton-desktop" ]
    && kacheRustfsMismatches == [ ];

  niks3Port = 39400;
  niks3StoragePort = 39500;
  niks3StorageAddress = "100.100.103.95";
  niks3StorageDataDir = "/var/lib/rustfs-niks3-cache";
  niks3StorageResourceWeight = 10;
  niks3MaintenanceMarker = "/run/niks3-maintenance-window";
  niks3ServerUrl = "http://100.100.103.95:${toString niks3Port}";
  niks3UploadBatchSize = 1;
  niks3MaxConcurrentUploads = 1;
  niks3BucketName = "onix-niks3";
  niks3PublicKeyPrefix = "onix-niks3-1:";
  niks3Machines = [
    "aspen1"
    "aspen2"
    "aspen3"
    "britton-desktop"
  ];
  niks3Aspen1 = self.nixosConfigurations.aspen1.config;
  niks3ServerSettings = niks3Aspen1.services.niks3;
  niks3StorageUnit = niks3Aspen1.systemd.services.rustfs-niks3-cache;
  niks3Provisioners = builtins.filter (
    machine:
    builtins.hasAttr "niks3-storage-provision"
      self.nixosConfigurations.${machine}.config.systemd.services
  ) niks3Machines;
  niks3UploaderMismatches = builtins.filter (
    machine:
    let
      machineConfig = self.nixosConfigurations.${machine}.config;
    in
    !(builtins.hasAttr "niks3-auto-upload" machineConfig.systemd.services)
    || machineConfig.services."niks3-auto-upload".batchSize != niks3UploadBatchSize
    || machineConfig.services."niks3-auto-upload".maxConcurrentUploads != niks3MaxConcurrentUploads
    || machineConfig.systemd.sockets.niks3-auto-upload.wantedBy != [ ]
    ||
      machineConfig.systemd.services.niks3-auto-upload.unitConfig.ConditionPathExists
      != niks3MaintenanceMarker
    || !(builtins.elem niks3ServerUrl machineConfig.nix.settings.extra-substituters)
    || !(lib.any (
      key: lib.hasPrefix niks3PublicKeyPrefix key
    ) machineConfig.nix.settings.extra-trusted-public-keys)
  ) niks3Machines;
  niks3FirewallValid =
    builtins.elem niks3Port niks3Aspen1.networking.firewall.interfaces.tailscale0.allowedTCPPorts
    && builtins.elem niks3StoragePort niks3Aspen1.networking.firewall.interfaces.tailscale0.allowedTCPPorts
    && !(builtins.elem niks3Port niks3Aspen1.networking.firewall.allowedTCPPorts)
    && !(builtins.elem niks3StoragePort niks3Aspen1.networking.firewall.allowedTCPPorts);
  niks3ServerGeneratedValid =
    niks3ServerSettings.enable
    && niks3ServerSettings.httpAddr == "100.100.103.95:${toString niks3Port}"
    && niks3ServerSettings.s3.bucket == niks3BucketName
    && niks3ServerSettings.s3.endpoint == "${niks3StorageAddress}:${toString niks3StoragePort}"
    && niks3ServerSettings.s3.bucketLookup == "path"
    && !niks3ServerSettings.s3.useSSL
    && niks3ServerSettings.readProxy.enable
    && niks3Aspen1.systemd.services.niks3.serviceConfig.User == "niks3"
    && niks3Aspen1.systemd.services.niks3.serviceConfig.CPUWeight == niks3StorageResourceWeight
    && niks3Aspen1.systemd.services.niks3.serviceConfig.IOWeight == niks3StorageResourceWeight
    &&
      niks3StorageUnit.environment.RUSTFS_ADDRESS == "${niks3StorageAddress}:${toString niks3StoragePort}"
    && niks3StorageUnit.environment.RUSTFS_VOLUMES == niks3StorageDataDir
    && niks3StorageUnit.serviceConfig.ReadWritePaths == [ niks3StorageDataDir ]
    && niks3StorageUnit.serviceConfig.CPUWeight == niks3StorageResourceWeight
    && niks3StorageUnit.serviceConfig.IOWeight == niks3StorageResourceWeight;
  niks3StorageCredentialFiles = niks3Aspen1.clan.core.vars.generators.niks3-nix-cache-storage.files;
  niks3CredentialsValid =
    niks3StorageCredentialFiles."access-key".owner == "niks3"
    && niks3StorageCredentialFiles."access-key".mode == "0400"
    && niks3StorageCredentialFiles."secret-key".owner == "niks3"
    && niks3StorageCredentialFiles."signing-key".owner == "niks3";
  niks3MetadataBackupCredential =
    niks3Aspen1.clan.core.vars.generators."niks3-nix-cache-metadata-backup".files."aws-env";
  niks3MetadataBackupValid =
    niks3Aspen1.services.postgresqlBackup.enable
    && niks3Aspen1.services.postgresqlBackup.databases == [ "niks3" ]
    && niks3Aspen1.services.postgresqlBackup.location == "/var/backup/niks3"
    && builtins.hasAttr "niks3-metadata-backup-provision" niks3Aspen1.systemd.services
    && builtins.hasAttr "niks3-metadata-backup-upload" niks3Aspen1.systemd.services
    &&
      builtins.elem "niks3-metadata-backup-upload.service"
        niks3Aspen1.systemd.services."postgresqlBackup-niks3".unitConfig.OnSuccess
    && niks3MetadataBackupCredential.mode == "0400";
  niks3QueueMetricMismatches = builtins.filter (
    machine:
    let
      machineConfig = self.nixosConfigurations.${machine}.config;
    in
    !(builtins.hasAttr "niks3-queue-metrics" machineConfig.systemd.services)
    || !(builtins.hasAttr "niks3-queue-metrics" machineConfig.systemd.timers)
    || !(builtins.elem "textfile" machineConfig.services.prometheus.exporters.node.enabledCollectors)
    || !(builtins.elem "--collector.textfile.directory=/var/lib/prometheus-node-exporter-text-files" machineConfig.services.prometheus.exporters.node.extraFlags)
  ) niks3Machines;
  storageMonitoringConfig = self.nixosConfigurations.britton-desktop.config;
  storageMonitoringRules = lib.concatStringsSep "\n" storageMonitoringConfig.services.prometheus.rules;
  storageMonitoringRuleFiles =
    (lib.imap0 (
      idx: ruleText: pkgs.writeText "britton-desktop-prom-rule-${toString idx}.yml" ruleText
    ) storageMonitoringConfig.services.prometheus.rules)
    ++ storageMonitoringConfig.services.prometheus.ruleFiles;
  storageMonitoringValid =
    storageMonitoringConfig.services.prometheus.exporters.blackbox.enable
    && storageMonitoringConfig.services.prometheus.exporters.blackbox.listenAddress == "127.0.0.1"
    && lib.any (
      scrape: scrape.job_name == "storage-coordination-health"
    ) storageMonitoringConfig.services.prometheus.scrapeConfigs
    && lib.hasInfix "Niks3UploadQueueCritical" storageMonitoringRules
    && lib.hasInfix "StorageCoordinationProbeFailed" storageMonitoringRules
    && lib.hasInfix "StorageCoordinationProbeSlow" storageMonitoringRules
    && lib.hasInfix "BuildStorageLowCapacity" storageMonitoringRules
    && storageMonitoringRuleFiles != [ ];

  qwenDesktopService = storageMonitoringConfig.systemd.services.qwen38-p150x2;
  qwenDesktopUnitText = storageMonitoringConfig.systemd.units."qwen38-p150x2.service".text or "";
  qwenDesktopResilienceValid =
    (qwenDesktopService.serviceConfig.LimitCORE or null) == "0"
    && (qwenDesktopService.startLimitBurst or null) == 3
    && (qwenDesktopService.startLimitIntervalSec or null) == 300
    && (qwenDesktopService.serviceConfig.RestartSec or null) == "15s"
    && lib.hasInfix "LimitCORE=0" qwenDesktopUnitText
    && lib.hasInfix "StartLimitBurst=3" qwenDesktopUnitText
    && lib.hasInfix "StartLimitIntervalSec=300" qwenDesktopUnitText
    && lib.hasInfix "RestartSec=15s" qwenDesktopUnitText;
  fleetResilienceRequiredTokens = [
    "SystemdUnitCrashLoop"
    "CoreFleetServiceInactive"
    "kiln-fleet"
    "kiln-web-service"
    "molten"
    "onix-mesh-continuity"
  ];

  rexSwitchSafeMachines = [
    "aspen1"
    "aspen3"
    "britton-desktop"
  ];
  rexSwitchSafetyViolations = builtins.filter (
    machine:
    let
      machineConfig = self.nixosConfigurations.${machine}.config;
      rexService = machineConfig.systemd.user.services.rex or { };
      rexUnitText = machineConfig.systemd.user.units."rex.service".text or "";
    in
    (rexService.restartIfChanged or true) != false
    || (rexService.stopIfChanged or true) != false
    || !(lib.hasInfix "X-RestartIfChanged=false" rexUnitText)
    || !(lib.hasInfix "X-StopIfChanged=false" rexUnitText)
  ) rexSwitchSafeMachines;
  rexAutoResurrectExecStarts = map (
    machine:
    self.nixosConfigurations.${machine}.config.systemd.user.services.rex-auto-resurrect.serviceConfig.ExecStart
  ) rexSwitchSafeMachines;
in
{
  checks = {
    upmpdcli-mpd-credentials = upmpdcliCredentialCheck;
    module-registry-sync = pkgs.runCommand "module-registry-sync" { } ''
      ${lib.optionalString (inRegistryNoDisk != [ ]) ''
        echo "Modules in the Nickel schema registry but missing from modules/default.nix:"
        echo "  ${lib.concatStringsSep " " inRegistryNoDisk}"
        echo ""
      ''}
      ${lib.optionalString (onDiskNoRegistry != [ ]) ''
        echo "Modules in modules/default.nix but not registered in modules/schemas.ncl:"
        echo "  ${lib.concatStringsSep " " onDiskNoRegistry}"
        echo ""
      ''}
      ${lib.optionalString (modulesWithoutSchema != [ ]) ''
        echo "Modules missing schema.ncl (needed for settings contract validation):"
        echo "  ${lib.concatStringsSep " " modulesWithoutSchema}"
        echo ""
      ''}
      ${lib.optionalString
        (inRegistryNoDisk != [ ] || onDiskNoRegistry != [ ] || modulesWithoutSchema != [ ])
        ''
          echo "Fix: update modules/schemas.ncl and/or add schema.ncl to each module"
          exit 1
        ''
      }
      touch $out
    '';

    # Positive and negative settings coverage for
    # r[verify onix.tenstorrent.model_process_isolation.devices] and
    # r[verify onix.tenstorrent.model_performance.trace_replay].
    llamacpp-server-settings = pkgs.runCommand "llamacpp-server-settings" { } ''
      ${lib.optionalString (llamacppPositiveErrors != [ ]) ''
        echo "Valid llamacpp-server settings produced unexpected errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" llamacppPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (missingLlamacppNegativeFields != [ ]) ''
        echo "Invalid llamacpp-server settings did not report expected fields:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" missingLlamacppNegativeFields)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" llamacppNegativeErrors)}
        exit 1
      ''}
      touch $out
    '';

    sglang-diffusion-settings = pkgs.runCommand "sglang-diffusion-settings" { } ''
      ${lib.optionalString (sglangPositiveErrors != [ ]) ''
        echo "Valid sglang-diffusion settings produced unexpected errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" sglangPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (missingSglangNegativeFields != [ ]) ''
        echo "Invalid sglang-diffusion settings did not report expected fields:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" missingSglangNegativeFields)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" sglangNegativeErrors)}
        exit 1
      ''}
      touch $out
    '';

    # Positive and negative settings coverage for
    # r[verify onix.tenstorrent.vllm.p150_llama] and
    # r[verify onix.tenstorrent.vllm.secrets].
    tt-inference-server-settings = pkgs.runCommand "tt-inference-server-settings" { } ''
      ${lib.optionalString (ttInferenceServerPositiveErrors != [ ]) ''
        echo "Valid tt-inference-server settings produced unexpected errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" ttInferenceServerPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (missingTtInferenceServerNegativeFields != [ ]) ''
        echo "Invalid tt-inference-server settings did not report expected fields:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" missingTtInferenceServerNegativeFields)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" ttInferenceServerNegativeErrors)}
        exit 1
      ''}
      touch $out
    '';

    rustfs-settings = pkgs.runCommand "rustfs-settings" { } ''
      ${lib.optionalString (rustfsPositiveErrors != [ ]) ''
        echo "Valid rustfs settings produced unexpected errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" rustfsPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (missingRustfsNegativeFields != [ ]) ''
        echo "Invalid rustfs settings did not report expected fields:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" missingRustfsNegativeFields)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" rustfsNegativeErrors)}
        exit 1
      ''}
      ${lib.optionalString (rustfsBackupPositiveErrors != [ ]) ''
        echo "Valid RustFS backup settings produced semantic errors"
        exit 1
      ''}
      ${lib.optionalString (rustfsBackupMissingNegativeCases != [ ]) ''
        echo "Invalid RustFS backup settings did not report expected semantic errors"
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.recovery]
    rustfs-backup-generated = pkgs.runCommand "rustfs-backup-generated" { } ''
      ${lib.optionalString (!rustfsBackupGeneratedValid) ''
        echo "RustFS authority backup or restore units drifted"
        exit 1
      ''}
      grep -Fq -- '! -name MANIFEST.b3' ${rustfsBackupService.serviceConfig.ExecStart}
      ! grep -Fq -- 'find . -type f -print0' ${rustfsBackupService.serviceConfig.ExecStart}
      touch $out
    '';

    # r[verify onix.rustfs_cluster.validation]
    rustfs-topology = pkgs.runCommand "rustfs-topology" { } ''
      ${lib.optionalString (rustfsTopologyPositiveErrors != [ ]) ''
        echo "Valid RustFS topologies produced unexpected errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" rustfsTopologyPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (rustfsTopologyMissingNegativeCases != [ ]) ''
        echo "Invalid RustFS topologies did not report expected errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" rustfsTopologyMissingNegativeCases)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" rustfsTopologyNegativeErrors)}
        exit 1
      ''}
      ${lib.optionalString (rustfsMissingNetlinkMachines != [ ]) ''
        echo "RustFS cannot enumerate local interfaces without AF_NETLINK:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" rustfsMissingNetlinkMachines)}
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.storage]
    # r[verify onix.rustfs_build_caches.verification]
    rustfs-bucket-policy = pkgs.runCommand "rustfs-bucket-policy" { } ''
      ${lib.optionalString (rustfsBucketPolicyTests.positiveErrors != [ ]) ''
        echo "Valid RustFS bucket policy settings produced errors"
        exit 1
      ''}
      ${lib.optionalString (rustfsBucketPolicyTests.negativeFailures != [ ]) ''
        echo "Invalid RustFS bucket policy settings were accepted"
        exit 1
      ''}
      ${lib.optionalString (!rustfsBucketPolicyTests.objectResourceIsScoped) ''
        echo "RustFS object policy escaped its bucket"
        exit 1
      ''}
      ${lib.optionalString (!rustfsBucketPolicyTests.objectActionsAreExplicit) ''
        echo "RustFS object policy is missing actions or contains a wildcard"
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.celld_rustfs.package]
    celld-package = pkgs.runCommand "celld-package" { } ''
      actual="$(${lib.getExe pkgs.celld} --version)"
      test "$actual" = "celld 0.3.0"
      touch $out
    '';

    # r[verify onix.celld_rustfs.validation]
    celld-settings = pkgs.runCommand "celld-settings" { } ''
      ${lib.optionalString (celldPositiveErrors != [ ]) ''
        echo "Valid Celld settings produced unexpected type errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (missingCelldNegativeFields != [ ]) ''
        echo "Invalid Celld settings did not report expected fields:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" missingCelldNegativeFields)}
        exit 1
      ''}
      ${lib.optionalString (celldSettingsPositiveErrors != [ ]) ''
        echo "Valid Celld settings produced semantic errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldSettingsPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (celldSettingsMissingNegativeCases != [ ]) ''
        echo "Invalid Celld settings did not report expected semantic errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldSettingsMissingNegativeCases)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldSettingsNegativeErrors)}
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.celld_rustfs.composition]
    # r[verify onix.celld_rustfs.security]
    # r[verify onix.site_celld_fleet.composition]
    # r[verify onix.site_celld_fleet.credentials]
    # r[verify onix.site_celld_fleet.validation]
    celld-generated = pkgs.runCommand "celld-generated" { } ''
      ${lib.optionalString (builtins.length celldProvisionerMachines != 1) ''
        echo "Celld requires exactly one storage provisioner; found:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldProvisionerMachines)}
        exit 1
      ''}
      ${lib.optionalString (celldMissingServices != [ ]) ''
        echo "Celld service is missing from fleet machines:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldMissingServices)}
        exit 1
      ''}
      ${lib.optionalString (celldStorageEndpointMismatches != [ ]) ''
        echo "Celld nodes are not aligned with local RustFS endpoints:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldStorageEndpointMismatches)}
        exit 1
      ''}
      ${lib.optionalString (celldTailnetFirewallMismatches != [ ]) ''
        echo "Celld firewall ports are not Tailnet-only on:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" celldTailnetFirewallMismatches)}
        exit 1
      ''}
      ${lib.optionalString (!celldDesktopClockProviderValid) ''
        echo "Celld requires Chrony on the NetworkManager-managed desktop"
        exit 1
      ''}
      ${lib.optionalString (!siteCelldPortsAvoidEphemeralRange) ''
        echo "Site Celld listener ports overlap the default Linux ephemeral range"
        exit 1
      ''}
      ${lib.optionalString (siteCelldProvisionerMachines != [ "aspen3" ]) ''
        echo "Site Celld requires aspen3 as its only storage provisioner; found:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldProvisionerMachines)}
        exit 1
      ''}
      ${lib.optionalString (siteCelldMissingServices != [ ]) ''
        echo "Site Celld service is missing from fleet machines:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldMissingServices)}
        exit 1
      ''}
      ${lib.optionalString (siteCelldMissingIngressServices != [ ]) ''
        echo "Site Celld compatibility ingress is missing from fleet machines:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldMissingIngressServices)}
        exit 1
      ''}
      ${lib.optionalString (siteCelldBackendListenerMismatches != [ ]) ''
        echo "Site Celld backend listeners are not isolated behind ingress:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldBackendListenerMismatches)}
        exit 1
      ''}
      ${lib.optionalString (siteCelldStorageEndpointMismatches != [ ]) ''
        echo "Site Celld nodes are not aligned with local RustFS endpoints:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldStorageEndpointMismatches)}
        exit 1
      ''}
      ${lib.optionalString (siteCelldBucketMismatches != [ ]) ''
        echo "Site Celld nodes do not use the dedicated bucket:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldBucketMismatches)}
        exit 1
      ''}
      ${lib.optionalString (siteCelldIsolationMismatches != [ ]) ''
        echo "Site and lab Celld runtime resources overlap on:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldIsolationMismatches)}
        exit 1
      ''}
      ${lib.optionalString (siteCelldTailnetFirewallMismatches != [ ]) ''
        echo "Site Celld firewall ports are not Tailnet-only on:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" siteCelldTailnetFirewallMismatches)}
        exit 1
      ''}
      ${lib.optionalString (!siteCelldPublisherCredentialValid) ''
        echo "Site Celld publisher credential ownership is unsafe"
        exit 1
      ''}
      ${lib.optionalString (!celldLabPublisherCredentialAbsent) ''
        echo "Celld lab unexpectedly exposes a publisher credential"
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.bookshelf.package]
    bookshelf-package = pkgs.runCommand "bookshelf-package" { } ''
      test -x ${lib.escapeShellArg "${pkgs.bookshelf}/bin/bookshelf-server"}
      test -x ${lib.escapeShellArg "${pkgs.bookshelf}/bin/bookshelf-sync"}
      test -f ${lib.escapeShellArg "${pkgs.bookshelf}/share/doc/bookshelf/LICENSE"}
      touch $out
    '';

    # r[verify onix.bookshelf.verification]
    bookshelf-settings = pkgs.runCommand "bookshelf-settings" { } ''
      ${lib.optionalString (bookshelfPositiveErrors != [ ]) ''
        echo "Valid Bookshelf settings produced unexpected type errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" bookshelfPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (missingBookshelfNegativeFields != [ ]) ''
        echo "Invalid Bookshelf settings did not report expected fields:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" missingBookshelfNegativeFields)}
        exit 1
      ''}
      ${lib.optionalString (bookshelfSettingsPositiveErrors != [ ]) ''
        echo "Valid Bookshelf settings produced semantic errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" bookshelfSettingsPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (bookshelfSettingsMissingNegativeCases != [ ]) ''
        echo "Invalid Bookshelf settings did not report expected semantic errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" bookshelfSettingsMissingNegativeCases)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (builtins.toJSON bookshelfSettingsNegativeErrors)}
        exit 1
      ''}
      ${lib.optionalString (bookshelfSettingsTests.intakeDisabledErrors != [ ]) ''
        echo "Bookshelf settings without the upload endpoint produced intake errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" bookshelfSettingsTests.intakeDisabledErrors)}
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.bookshelf.storage]
    # r[verify onix.bookshelf.network]
    # r[verify onix.bookshelf.runtime]
    bookshelf-generated = pkgs.runCommand "bookshelf-generated" { } ''
      ${lib.optionalString (!bookshelfEnvironmentValid) ''
        echo "Bookshelf does not use the reviewed filesystem and Tailnet listener environment"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfSandboxValid) ''
        echo "Bookshelf lost its dedicated account or strict writable-path sandbox"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfTailnetFirewallValid) ''
        echo "Bookshelf port is not restricted to tailscale0"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfPrivateDirectoriesValid) ''
        echo "Bookshelf private datapool directories lost their owner or mode"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfPublishServicePresent) ''
        echo "Bookshelf operator publishing service is missing"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfImportToolPresent) ''
        echo "Bookshelf operator import command is missing or duplicated"
        exit 1
      ''}
      ${lib.optionalString bookshelfImportToolPresent ''
        if ${lib.getExe (builtins.head bookshelfImportTools)} >/dev/null 2>&1; then
          echo "Bookshelf import command accepted missing input"
          exit 1
        fi
      ''}
      ${lib.optionalString (!bookshelfFetchToolPresent) ''
        echo "Bookshelf operator fetch command is missing or duplicated"
        exit 1
      ''}
      ${lib.optionalString bookshelfFetchToolPresent ''
        if ${lib.getExe (builtins.head bookshelfFetchTools)} --help >/dev/null 2>&1; then
          echo "Bookshelf fetch command accepted no provider"
          exit 1
        fi
      ''}
      touch $out
    '';

    # r[verify onix.bookshelf.intake]
    bookshelf-intake-behavior =
      pkgs.runCommand "bookshelf-intake-behavior"
        {
          nativeBuildInputs = [ (pkgs.python3.withPackages (python: [ python.pytest ])) ];
        }
        ''
          export PYTHONDONTWRITEBYTECODE=1
          export BOOKSHELF_INTAKE_SCRIPT=${../modules/bookshelf/intake.py}
          python3 -m pytest -q -p no:cacheprovider ${../tests/test_bookshelf_intake.py}
          touch "$out"
        '';

    # r[verify onix.bookshelf.intake]
    # r[verify onix.bookshelf.calibre_write]
    bookshelf-intake-generated = pkgs.runCommand "bookshelf-intake-generated" { } ''
      ${lib.optionalString (!bookshelfIntakeEnvironmentValid) ''
        echo "Bookshelf upload endpoint is missing or lost its reviewed listener, storage, lock or Calibre source address"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfIntakeSandboxValid) ''
        echo "Bookshelf upload endpoint lost its dedicated account or strict writable-path sandbox"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfIntakeFirewallValid) ''
        echo "Bookshelf upload port is not restricted to tailscale0"
        exit 1
      ''}
      ${lib.optionalString (!bookshelfPublishLocked) ''
        echo "bookshelf-publish does not take the lock the upload endpoint holds while publishing"
        exit 1
      ''}
      ${lib.optionalString (!calibreWriteBoundaryValid) ''
        echo "Calibre must trust writes only from the upload endpoint's dedicated loopback address"
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.bookshelf.calibre_write]
    calibre-settings = pkgs.runCommand "calibre-settings" { } ''
      ${lib.optionalString (calibreSettingsTests.positiveErrors != [ ]) ''
        echo "Valid Calibre settings produced semantic errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" calibreSettingsTests.positiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (calibreSettingsTests.missingNegativeCases != [ ]) ''
        echo "Unsafe Calibre trustedIps were accepted:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" calibreSettingsTests.missingNegativeCases)}
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.kache]
    kache-package = pkgs.runCommand "kache-package" { nativeBuildInputs = [ pkgs.kache ]; } ''
      actual="$(kache --version)"
      if [ "$actual" != "kache 0.16.0" ]; then
        echo "Unexpected Kache version: $actual"
        exit 1
      fi
      if kache unsupported-command >/dev/null 2>&1; then
        echo "Kache accepted an unsupported command"
        exit 1
      fi
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.verification]
    kache-rustfs-settings = pkgs.runCommand "kache-rustfs-settings" { } ''
      ${lib.optionalString (kacheRustfsPositiveErrors != [ ]) ''
        echo "Valid Kache RustFS settings produced type errors"
        exit 1
      ''}
      ${lib.optionalString (missingKacheRustfsNegativeFields != [ ]) ''
        echo "Invalid Kache RustFS settings did not report expected fields"
        exit 1
      ''}
      ${lib.optionalString (kacheRustfsSemanticPositiveErrors != [ ]) ''
        echo "Valid Kache RustFS settings produced semantic errors"
        exit 1
      ''}
      ${lib.optionalString (kacheRustfsMissingNegativeCases != [ ]) ''
        echo "Invalid Kache RustFS settings did not report expected semantic errors"
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.verification]
    niks3-settings = pkgs.runCommand "niks3-settings" { } ''
      ${lib.optionalString (niks3PositiveErrors != [ ]) ''
        echo "Valid niks3 settings produced type errors"
        exit 1
      ''}
      ${lib.optionalString (missingNiks3NegativeFields != [ ]) ''
        echo "Invalid niks3 settings did not report expected fields"
        exit 1
      ''}
      ${lib.optionalString (niks3SemanticPositiveErrors != [ ]) ''
        echo "Valid niks3 settings produced semantic errors"
        exit 1
      ''}
      ${lib.optionalString (niks3MissingNegativeCases != [ ]) ''
        echo "Invalid niks3 settings did not report expected semantic errors"
        exit 1
      ''}
      touch $out
    '';

    llm-agents-settings = pkgs.runCommand "llm-agents-settings" { } ''
      ${lib.optionalString (llmAgentsPositiveErrors != [ ]) ''
        echo "Valid llm-agents settings produced unexpected errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" llmAgentsPositiveErrors)}
        exit 1
      ''}
      ${lib.optionalString (missingLlmAgentsNegativeFields != [ ]) ''
        echo "Invalid llm-agents settings did not report expected fields:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" missingLlmAgentsNegativeFields)}
        echo "Actual errors:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" llmAgentsNegativeErrors)}
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.kache]
    kache-rustfs-generated = pkgs.runCommand "kache-rustfs-generated" { } ''
      ${lib.optionalString (!kacheRustfsGeneratedValid) ''
        echo "Kache RustFS runtime, credentials, provisioner, or sync command drifted"
        exit 1
      ''}
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.monitoring]
    storage-monitoring-generated = pkgs.runCommand "storage-monitoring-generated" { } ''
      ${lib.optionalString (niks3QueueMetricMismatches != [ ]) ''
        echo "niks3 queue metrics are missing from fleet nodes"
        exit 1
      ''}
      ${lib.optionalString (!storageMonitoringValid) ''
        echo "storage blackbox probes or alert rules drifted"
        exit 1
      ''}
      cat ${lib.concatMapStringsSep " " (f: lib.escapeShellArg "${f}") storageMonitoringRuleFiles} > "$TMPDIR/all-rules.yml"
      grep -Fq 'SystemdUnitCrashLoop' "$TMPDIR/all-rules.yml"
      grep -Fq 'CoreFleetServiceInactive' "$TMPDIR/all-rules.yml"
      grep -Fq 'node="%s"' ${niks3Aspen1.systemd.services.niks3-queue-metrics.serviceConfig.ExecStart}
      ! grep -Fq 'node=%s' ${niks3Aspen1.systemd.services.niks3-queue-metrics.serviceConfig.ExecStart}
      touch $out
    '';

    # r[verify onix.rustfs_build_caches.niks3]
    # r[verify onix.rustfs_build_caches.uploaders]
    niks3-generated = pkgs.runCommand "niks3-generated" { } ''
      ${lib.optionalString (builtins.length niks3Provisioners != 1) ''
        echo "niks3 requires exactly one RustFS provisioner"
        exit 1
      ''}
      ${lib.optionalString (niks3UploaderMismatches != [ ]) ''
        echo "niks3 upload, substitution, or signing trust is missing on fleet nodes"
        exit 1
      ''}
      ${lib.optionalString (!niks3FirewallValid) ''
        echo "niks3 port is not restricted to tailscale0"
        exit 1
      ''}
      ${lib.optionalString (!niks3ServerGeneratedValid) ''
        echo "niks3 server package, RustFS backend, read proxy, or service user drifted"
        exit 1
      ''}
      ${lib.optionalString (!niks3CredentialsValid) ''
        echo "niks3 storage or signing credentials lost private ownership"
        exit 1
      ''}
      ${lib.optionalString (!niks3MetadataBackupValid) ''
        echo "niks3 metadata backup authority drifted"
        exit 1
      ''}
      touch $out
    '';

    rex-service-switch-safety = pkgs.runCommand "rex-service-switch-safety" { } ''
      ${lib.optionalString (rexSwitchSafetyViolations != [ ]) ''
        echo "rex.service must disable restartIfChanged/stopIfChanged so switch-to-configuration never kills live Rex or deploy sessions:"
        printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" rexSwitchSafetyViolations)}
        exit 1
      ''}
      ${lib.concatMapStringsSep "\n" (execStart: ''
        grep -Fq '/bin/nu' ${execStart}
        grep -Fq 'let rex_niri_bin = "' ${execStart}
        grep -Fq '/bin/rex-niri"' ${execStart}
        grep -Fq '^$rex_niri_bin resurrect local --resume-programs' ${execStart}
      '') rexAutoResurrectExecStarts}
      touch $out
    '';

    desktop-resilience-generated =
      pkgs.runCommand "desktop-resilience-generated"
        {
          nativeBuildInputs = [ pkgs.prometheus.cli ];
        }
        ''
          ${lib.optionalString (!qwenDesktopResilienceValid) ''
            echo "britton-desktop qwen38-p150x2.service must disable coredumps (LimitCORE=0) and bound restarts (StartLimitIntervalSec=300, StartLimitBurst=3, RestartSec=15s)"
            exit 1
          ''}
          cat ${lib.concatMapStringsSep " " (f: lib.escapeShellArg "${f}") storageMonitoringRuleFiles} > "$TMPDIR/all-rules.yml"
          ${lib.concatMapStringsSep "\n" (token: ''
            if ! grep -Fq ${lib.escapeShellArg token} "$TMPDIR/all-rules.yml"; then
              echo "britton-desktop Prometheus rules missing required fleet resilience token: ${token}"
              exit 1
            fi
          '') fleetResilienceRequiredTokens}
          if grep -Fq 'rex-tailscale-serve' "$TMPDIR/all-rules.yml"; then
            echo "britton-desktop Prometheus rules must not watch retired rex-tailscale-serve by default"
            exit 1
          fi
          ${lib.concatMapStringsSep "\n" (ruleFile: ''
            promtool check rules ${ruleFile}
          '') storageMonitoringRuleFiles}
          touch $out
        '';

    rex-agy-osc7577-resume =
      let
        rexPkg = self.inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
        desktopPackages = self.nixosConfigurations.britton-desktop.config.environment.systemPackages;
        findPkg =
          name:
          lib.findFirst (pkg: (pkg.pname or pkg.name or "") == name) (throw "missing package ${name} on britton-desktop") desktopPackages;
        rexOsc7501HookPkg = findPkg "rex-osc7501-hook";
        agySetupPkg = findPkg "agy-rex-osc7501-setup";
      in
      pkgs.runCommand "rex-agy-osc7577-resume"
        {
          nativeBuildInputs = [
            pkgs.python3
            pkgs.jq
            pkgs.nodejs
          ];
        }
        ''
          export HOME="$TMPDIR/home"
          mkdir -p "$HOME"

          # 1. Verify modules/rex/init.lua passes `rex config check` and defines both resume.trust.agy and resume.trust.omp
          REX_CONFIG=${../modules/rex/init.lua} ${lib.getExe rexPkg} config check --json > "$TMPDIR/rex-config.json"
          python3 - "$TMPDIR/rex-config.json" <<'PY'
          import json, sys

          with open(sys.argv[1], "r", encoding="utf-8") as fh:
              data = json.load(fh)
          assert data.get("diagnostics") == [], data.get("diagnostics")
          rules = {r["name"]: r for r in data.get("resume_rules", [])}
          assert "agy" in rules, f"missing agy resume rule in {list(rules)}"
          agy = rules["agy"]
          rule = agy["rule"]
          assert rule["command"] == ["agy", "--conversation", {"match": "uuid"}], rule["command"]
          flags = rule["flags"]
          assert flags["-c"] == "drop", flags
          assert flags["--continue"] == "drop", flags
          assert flags["--conversation"] == {"1": "drop", "values": 1}, flags["--conversation"]
          for forbidden in ("-p", "--print", "--prompt"):
              assert forbidden not in flags, f"print flag {forbidden} must not be trusted"
          assert "ANTIGRAVITY_CLI_CONFIG_DIR" in agy.get("kept_env", []), agy

          assert "omp" in rules, f"missing omp resume rule in {list(rules)}"
          omp = rules["omp"]
          omp_rule = omp["rule"]
          assert omp_rule["command"] == ["omp", "--resume", {"match": "uuid"}], omp_rule["command"]
          omp_flags = omp_rule["flags"]
          assert omp_flags["-c"] == "drop", omp_flags
          assert omp_flags["--continue"] == "drop", omp_flags
          assert omp_flags["-r"] == {"1": "drop", "values": "optional"}, omp_flags["-r"]
          assert omp_flags["--resume"] == {"1": "drop", "values": "optional"}, omp_flags["--resume"]
          assert omp_flags["--restore"] == {"1": "drop", "values": "optional"}, omp_flags["--restore"]
          for forbidden in ("-p", "--print", "--mode", "--no-session", "--export"):
              assert forbidden not in omp_flags, f"non-interactive flag {forbidden} must not be trusted"
          assert "OMP_PROFILE" in omp.get("kept_env", []), omp
          assert "PI_CODING_AGENT_DIR" in omp.get("kept_env", []), omp
          PY

          # 2. Verify agy-rex-osc7501-setup writes SessionStart/PreInvocation/PostToolUse/Stop idempotently
          ${lib.getExe agySetupPkg}
          ${lib.getExe agySetupPkg}
          jq -e '
            .["rex-osc7501"].SessionStart[0].command == "/run/current-system/sw/bin/rex-osc7501-hook --antigravity SessionStart"
            and .["rex-osc7501"].PreInvocation[0].command == "/run/current-system/sw/bin/rex-osc7501-hook --antigravity PreInvocation"
            and .["rex-osc7501"].PostToolUse[0].hooks[0].command == "/run/current-system/sw/bin/rex-osc7501-hook --antigravity PostToolUse"
            and .["rex-osc7501"].Stop[0].command == "/run/current-system/sw/bin/rex-osc7501-hook --antigravity Stop"
          ' "$HOME/.gemini/config/hooks.json" >/dev/null

          # 3. Verify rex-osc7501-hook emits cryptographically valid OSC 7577 on a real PTY
          #    and injects interrupted-turn recovery context on SessionStart when needed
          python3 - ${lib.getExe rexOsc7501HookPkg} "$TMPDIR" <<'PY'
          import base64, hashlib, json, os, pty, re, select, subprocess, sys
          from pathlib import Path

          hook = sys.argv[1]
          tmpdir = Path(sys.argv[2])
          conv_id = "11111111-2222-3333-4444-555555555555"
          cwd = "/home/brittonr/git/onix-core"
          token = "test-secret-osc7577-token"

          def run_in_pty(payload, extra_env):
              master_fd, slave_fd = pty.openpty()
              env = os.environ.copy()
              env.pop("REX_SESSION", None)
              env.pop("REX_BLOCK", None)
              env.pop("OSC7577_TOKEN", None)
              env.pop("REX_OSC7577_OWNER_PID", None)
              env.update(extra_env)

              def attach_ctty():
                  os.setsid()
                  import fcntl, termios
                  fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)

              proc = subprocess.Popen(
                  [hook, "--antigravity", "SessionStart"],
                  stdin=subprocess.PIPE,
                  stdout=subprocess.PIPE,
                  stderr=subprocess.PIPE,
                  env=env,
                  preexec_fn=attach_ctty,
                  close_fds=True,
              )
              os.close(slave_fd)
              out, err = proc.communicate(json.dumps(payload).encode())
              tty_chunks = []
              while True:
                  r, _, _ = select.select([master_fd], [], [], 0.05)
                  if not r:
                      break
                  try:
                      chunk = os.read(master_fd, 65536)
                  except OSError:
                      break
                  if not chunk:
                      break
                  tty_chunks.append(chunk)
              os.close(master_fd)
              assert proc.returncode == 0, (proc.returncode, err)
              return json.loads(out.decode()), b"".join(tty_chunks).decode("utf-8", "replace")

          res, tty_out = run_in_pty(
              {"conversationId": conv_id, "cwd": cwd},
              {
                  "REX_BLOCK": "block:test",
                  "OSC7577_TOKEN": token,
                  "REX_OSC7577_OWNER_PID": "42424",
              },
          )
          assert res == {}, res
          assert "\x1b]7501;state=idle:app=agy:" in tty_out, repr(tty_out)
          m = re.search(r"\x1b\]7577;([^:\x1b]+(?::[^:\x1b]+)*):mac=([0-9a-f]{64})\x1b\\", tty_out)
          assert m, f"missing OSC 7577 in {tty_out!r}"
          body, mac = m.group(1), m.group(2)
          expected_mac = hashlib.sha256(f"{body}:{token}".encode()).hexdigest()
          assert mac == expected_mac, (mac, expected_mac)
          fields = dict(part.split("=", 1) for part in body.split(":"))
          assert fields["pid"] == "42424", fields
          assert fields["time"].isdigit(), fields
          argv = [base64.b64decode(a).decode() for a in fields["argv"].split(",")]
          assert argv == ["agy", "--conversation", conv_id], argv
          assert base64.b64decode(fields["cwd"]).decode() == cwd, fields

          # Negative: non-UUID conversationId must not emit OSC 7577
          res_bad, tty_bad = run_in_pty(
              {"conversationId": "not-a-uuid;rm -rf /", "cwd": cwd},
              {
                  "REX_BLOCK": "block:test",
                  "OSC7577_TOKEN": token,
                  "REX_OSC7577_OWNER_PID": "42424",
              },
          )
          assert res_bad == {}, res_bad
          assert "\x1b]7577;" not in tty_bad, repr(tty_bad)

          # Negative: missing OSC7577_TOKEN must not emit OSC 7577
          res_notok, tty_notok = run_in_pty(
              {"conversationId": conv_id, "cwd": cwd},
              {"REX_BLOCK": "block:test", "REX_OSC7577_OWNER_PID": "42424"},
          )
          assert res_notok == {}, res_notok
          assert "\x1b]7577;" not in tty_notok, repr(tty_notok)

          # Negative: outside Rex must emit nothing on TTY and still return {}
          res_norex, tty_norex = run_in_pty(
              {"conversationId": conv_id, "cwd": cwd},
              {"OSC7577_TOKEN": token, "REX_OSC7577_OWNER_PID": "42424"},
          )
          assert res_norex == {}, res_norex
          assert tty_norex == "", repr(tty_norex)

          # Recovery context: interrupted non-DONE step returns injectSteps
          tr_running = tmpdir / "running.jsonl"
          tr_running.write_text(
              json.dumps({"step_index": 12, "type": "RUN_COMMAND", "status": "RUNNING"}) + "\n",
              encoding="utf-8",
          )
          res_running, _ = run_in_pty(
              {"conversationId": conv_id, "cwd": cwd, "transcriptPath": str(tr_running)},
              {"REX_BLOCK": "block:test", "OSC7577_TOKEN": token, "REX_OSC7577_OWNER_PID": "42424"},
          )
          msg_running = res_running["injectSteps"][0]["systemMessage"]["systemMessage"]
          assert "12" in msg_running and "RUN_COMMAND" in msg_running and cwd in msg_running, res_running

          # Recovery context: PLANNER_RESPONSE with pending tool_calls returns injectSteps
          tr_pending = tmpdir / "pending_tools.jsonl"
          tr_pending.write_text(
              json.dumps({
                  "step_index": 7,
                  "type": "PLANNER_RESPONSE",
                  "status": "DONE",
                  "tool_calls": [{"name": "run_command"}],
              }) + "\n",
              encoding="utf-8",
          )
          res_pending, _ = run_in_pty(
              {"conversationId": conv_id, "cwd": cwd, "transcriptPath": str(tr_pending)},
              {"REX_BLOCK": "block:test", "OSC7577_TOKEN": token, "REX_OSC7577_OWNER_PID": "42424"},
          )
          msg_pending = res_pending["injectSteps"][0]["systemMessage"]["systemMessage"]
          assert "7" in msg_pending and "PLANNER_RESPONSE" in msg_pending and cwd in msg_pending, res_pending

          # Recovery context: USER_INPUT with no model reply returns injectSteps
          tr_user = tmpdir / "user_input.jsonl"
          tr_user.write_text(
              json.dumps({"step_index": 3, "type": "USER_INPUT", "status": "DONE"}) + "\n",
              encoding="utf-8",
          )
          res_user, _ = run_in_pty(
              {"conversationId": conv_id, "cwd": cwd, "transcriptPath": str(tr_user)},
              {"REX_BLOCK": "block:test", "OSC7577_TOKEN": token, "REX_OSC7577_OWNER_PID": "42424"},
          )
          msg_user = res_user["injectSteps"][0]["systemMessage"]["systemMessage"]
          assert "3" in msg_user and "USER_INPUT" in msg_user and cwd in msg_user, res_user

          # Clean transcript: final PLANNER_RESPONSE with status DONE and no tool_calls returns {}
          tr_clean = tmpdir / "clean.jsonl"
          tr_clean.write_text(
              json.dumps({"step_index": 15, "type": "PLANNER_RESPONSE", "status": "DONE", "content": "All done."}) + "\n",
              encoding="utf-8",
          )
          res_clean, _ = run_in_pty(
              {"conversationId": conv_id, "cwd": cwd, "transcriptPath": str(tr_clean)},
              {"REX_BLOCK": "block:test", "OSC7577_TOKEN": token, "REX_OSC7577_OWNER_PID": "42424"},
          )
          assert res_clean == {}, res_clean
          PY

          # 4. Verify modules/llm-agents/rex-osc7501.ts emits cryptographically valid OSC 7577 for omp on a real PTY
          python3 - ${../modules/llm-agents/rex-osc7501.ts} <<'PY'
          import base64, hashlib, os, pty, re, select, subprocess, sys

          ext_path = sys.argv[1]
          session_id = "01a2534b-9c86-73a0-a460-fcec93a1fea6"
          cwd = "/home/brittonr/git/onix-core"
          token = "test-secret-omp-osc7577-token"

          js_driver = r"""
          import { pathToFileURL } from "node:url";
          const { default: rexOsc7501 } = await import(pathToFileURL(process.argv[1]).href);
          const handlers = new Map();
          const pi = { on(ev, fn) { handlers.set(ev, fn); } };
          rexOsc7501(pi);
          const ctx = {
            sessionManager: {
              getSessionId: () => process.env.TEST_SESSION_ID,
              getCwd: () => process.env.TEST_CWD,
            },
          };
          const fn = handlers.get("session_start");
          if (fn) fn({}, ctx);
          """

          def run_omp_ext(extra_env):
              master_fd, slave_fd = pty.openpty()
              env = os.environ.copy()
              env.pop("REX_SESSION", None)
              env.pop("REX_BLOCK", None)
              env.pop("OSC7577_TOKEN", None)
              env.update(extra_env)

              def attach_ctty():
                  os.setsid()
                  import fcntl, termios
                  fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)

              proc = subprocess.Popen(
                  ["node", "--input-type=module", "-e", js_driver, "--", ext_path],
                  stdout=subprocess.PIPE,
                  stderr=subprocess.PIPE,
                  env=env,
                  preexec_fn=attach_ctty,
                  close_fds=True,
              )
              os.close(slave_fd)
              out, err = proc.communicate()
              tty_chunks = []
              while True:
                  r, _, _ = select.select([master_fd], [], [], 0.05)
                  if not r:
                      break
                  try:
                      chunk = os.read(master_fd, 65536)
                  except OSError:
                      break
                  if not chunk:
                      break
                  tty_chunks.append(chunk)
              os.close(master_fd)
              assert proc.returncode == 0, (proc.returncode, out, err)
              return proc.pid, b"".join(tty_chunks).decode("utf-8", "replace")

          pid, tty_out = run_omp_ext({
              "REX_BLOCK": "block:test",
              "OSC7577_TOKEN": token,
              "TEST_SESSION_ID": session_id,
              "TEST_CWD": cwd,
          })
          m = re.search(r"\x1b\]7577;([^:\x1b]+(?::[^:\x1b]+)*):mac=([0-9a-f]{64})\x1b\\", tty_out)
          assert m, f"missing omp OSC 7577 in {tty_out!r}"
          body, mac = m.group(1), m.group(2)
          expected_mac = hashlib.sha256(f"{body}:{token}".encode()).hexdigest()
          assert mac == expected_mac, (mac, expected_mac)
          fields = dict(part.split("=", 1) for part in body.split(":"))
          assert fields["pid"] == str(pid), (fields, pid)
          assert fields["time"].isdigit(), fields
          argv = [base64.b64decode(a).decode() for a in fields["argv"].split(",")]
          assert argv == ["omp", "--resume", session_id], argv
          assert base64.b64decode(fields["cwd"]).decode() == cwd, fields

          # Negative: missing OSC7577_TOKEN emits no OSC 7577
          _, tty_notok = run_omp_ext({
              "REX_BLOCK": "block:test",
              "TEST_SESSION_ID": session_id,
              "TEST_CWD": cwd,
          })
          assert "\x1b]7577;" not in tty_notok, repr(tty_notok)

          # Negative: non-UUID session ID emits no OSC 7577
          _, tty_bad = run_omp_ext({
              "REX_BLOCK": "block:test",
              "OSC7577_TOKEN": token,
              "TEST_SESSION_ID": "not-a-uuid",
              "TEST_CWD": cwd,
          })
          assert "\x1b]7577;" not in tty_bad, repr(tty_bad)
          PY
          touch $out
        '';
  };
}
