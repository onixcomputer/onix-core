{
  self,
  pkgs,
  lib,
  ...
}:
let
  instanceName = "mesh-llm-private-inference";
  serviceName = "mesh-llm-${instanceName}";
  generatorName = serviceName;
  apiPort = 9337;
  consolePort = 3131;
  meshPort = 47916;
  proxyActivationModel = "Qwen3-0.6B-Q4_K_M";
  proxyActivationContextSize = 512;
  meshEndpointUrl = "http://127.0.0.1:13305/v1";

  machineConfig = name: self.nixosConfigurations.${name}.config;
  # Clan's mesh-llm module passes the launch command in ExecStart and invites
  # as %d/<credential>. The OnixOS build (aspen2) runs the same command from
  # the unit script with invites under "$CREDENTIALS_DIRECTORY"/. Read either
  # as one command, so every check below applies to both.
  launchCommand =
    service:
    lib.replaceStrings [ ''"$CREDENTIALS_DIRECTORY"/'' ] [ "%d/" ] (
      if service.script != "" then service.script else service.serviceConfig.ExecStart
    );
  mkNode =
    {
      label,
      machineName,
      backendUnit,
    }:
    let
      config = machineConfig machineName;
      service = config.systemd.services.${serviceName};
    in
    {
      inherit
        label
        machineName
        backendUnit
        config
        service
        ;
      command = launchCommand service;
      credentials = service.serviceConfig.LoadCredential or [ ];
    };

  aspen1Node = mkNode {
    label = "Aspen1";
    machineName = "aspen1";
    backendUnit = "docker-diffusion-gemma.service";
  };
  # r[verify onix.mesh_llm.sidecar.research_only]
  # Aspen2 dropped its Qwen3.8 Flash Next backend and only provides research.
  aspen2Node = mkNode {
    label = "Aspen2";
    machineName = "aspen2";
    backendUnit = null;
  };
  retiredAspen2QwenServiceName = "llamacpp-server-qwen38-flash-next-aspen2";
  aspen2KeepsRetiredQwen =
    aspen2Node.config.systemd.services ? ${retiredAspen2QwenServiceName}
    || aspen2Node.config.clan.core.vars.generators ? "${retiredAspen2QwenServiceName}-huggingface"
    || lib.any (lib.hasPrefix "${retiredAspen2QwenServiceName}-huggingface/") (
      lib.attrNames aspen2Node.config.sops.secrets
    );
  aspen3Node = mkNode {
    label = "Aspen3";
    machineName = "aspen3";
    backendUnit = "lemonade.service";
  };
  desktopNode = mkNode {
    label = "Desktop";
    machineName = "britton-desktop";
    backendUnit = "qwen38-p150x2.service";
  };
  joinerNodes = [
    aspen2Node
    aspen3Node
    desktopNode
  ];
  meshNodes = [ aspen1Node ] ++ joinerNodes;

  usesDedicatedUser = node: node.service.serviceConfig.User == "mesh-llm";
  hasPrivateLaunchFlags =
    node:
    lib.hasInfix "--mesh-discovery-mode mdns" node.command
    && lib.hasInfix "--headless" node.command
    && !(lib.hasInfix "--publish" node.command)
    && !(lib.hasInfix "--auto" node.command)
    && !(lib.hasInfix "--listen-all" node.command);
  hasPluginAwareProxyActivation =
    node:
    lib.hasInfix "--model ${proxyActivationModel}" node.command
    && lib.hasInfix "--ctx-size ${toString proxyActivationContextSize}" node.command;
  deniesHostDevices = node: node.service.serviceConfig.PrivateDevices;
  ordersAfterBackend =
    node: node.backendUnit == null || builtins.elem node.backendUnit node.service.after;
  inferenceNodes = lib.filter (node: node.backendUnit != null) meshNodes;
  # The rendered plugin configuration, carrying the command's store context.
  # The OnixOS build passes an /etc path; check the file /etc receives.
  meshConfigFile =
    node:
    let
      words = lib.splitString " " node.command;
      index = lib.lists.findFirstIndex (word: word == "--config") null words;
      path = if index == null then "/missing-mesh-llm-config" else builtins.elemAt words (index + 1);
      etcName = lib.removePrefix "/etc/" path;
    in
    if lib.hasPrefix "/etc/" path && node.config.environment.etc ? ${etcName} then
      "${node.config.environment.etc.${etcName}.source}"
    else
      lib.addContextFrom node.command path;
  invitesGeneratorName = "${serviceName}-invites";
  meshNodeNames = lib.sort lib.lessThan (map (node: node.machineName) meshNodes);
  # A joiner loads an invite for every other node: joiners first, in name order, then the seed.
  expectedInvitePeers =
    node:
    lib.sort lib.lessThan (
      map (peer: peer.machineName) (lib.filter (peer: peer.machineName != node.machineName) joinerNodes)
    )
    ++ [ aspen1Node.machineName ];
  loadsInvitesInOrder =
    node:
    map (credential: builtins.head (lib.splitString ":" credential)) node.credentials
    == map (peer: "invite-${peer}") (expectedInvitePeers node);
  joinsInvitesInOrder =
    node:
    let
      peers = expectedInvitePeers node;
      inlineJoin =
        lib.hasInfix (lib.concatMapStringsSep " " (peer: "--join-file %d/invite-${peer}") peers)
          node.command
        && lib.length (lib.splitString "--join-file" node.command) - 1 == lib.length peers;
      loopJoin =
        lib.hasInfix (
          "for cred in " + lib.concatMapStringsSep " " (peer: "invite-${peer}") peers + "; do"
        ) node.command
        && lib.hasInfix ''join_args+=(--join-file "$f")'' node.command
        && lib.hasInfix ''"''${join_args[@]}"'' node.command;
    in
    inlineJoin || loopJoin;
  # The invite files a node deploys: from Clan's shared generator, or in the
  # OnixOS build from the same shared artifact, deployed as sops secrets
  # <generator>/<node> from onixos/secrets/shared.
  sharedInviteFiles =
    node:
    let
      generators = node.config.clan.core.vars.generators;
      prefix = "${invitesGeneratorName}/";
      secretNames = lib.filter (lib.hasPrefix prefix) (lib.attrNames node.config.sops.secrets);
      shared = name: lib.hasInfix "/shared/" (toString node.config.sops.secrets.${name}.sopsFile);
    in
    if generators ? ${invitesGeneratorName} then
      lib.optionals generators.${invitesGeneratorName}.share (
        lib.attrNames generators.${invitesGeneratorName}.files
      )
    else
      map (lib.removePrefix prefix) (lib.filter shared secretNames);
  hasInviteGenerator = node: lib.sort lib.lessThan (sharedInviteFiles node) == meshNodeNames;
  hasRetiredJoinGenerator = node: node.config.clan.core.vars.generators ? ${generatorName};
  tcpIsPrivate =
    node:
    !(builtins.elem apiPort node.config.networking.firewall.allowedTCPPorts)
    && !(builtins.elem consolePort node.config.networking.firewall.allowedTCPPorts);
  udpIsOpen = node: builtins.elem meshPort node.config.networking.firewall.allowedUDPPorts;

  meshSchema = self.lib.moduleSchemas.mesh-llm;
  dgxSparkBindInterface = "tailscale0";
  dgxFixtureInstanceName = "dgx-fixture";
  dgxFixtureServiceName = "mesh-llm-${dgxFixtureInstanceName}";
  dgxFixtureBackendUnit = "fixture-openai-backend.service";
  dgxFixtureJoinTokenPath = "/run/dgx-fixture-join-token";
  dgxFixtureSeedName = "fixture-seed";
  dgxFixtureInviteName = "invite-${dgxFixtureSeedName}";
  dgxFixtureSettings = lib.mapAttrs (_: field: field.default) meshSchema.default // {
    mode = "joiner";
    endpointUrl = meshEndpointUrl;
    inherit
      proxyActivationModel
      proxyActivationContextSize
      apiPort
      consolePort
      meshPort
      ;
    meshBindAddress = "0.0.0.0";
    meshBindInterface = dgxSparkBindInterface;
    meshName = "onix-private-inference";
    nodeName = null;
    backendUnit = dgxFixtureBackendUnit;
    backendExternallyManaged = false;
  };
  dgxFixtureConfig = {
    networking.hostName = dgxFixtureInstanceName;
    clan.core.vars.generators."${dgxFixtureServiceName}-invites".files.${dgxFixtureSeedName}.path =
      dgxFixtureJoinTokenPath;
  };
  meshServiceDefinition = (import ../modules/mesh-llm { schema = meshSchema; }) { inherit lib; };
  mkDgxFixtureModuleConfig =
    resolvedSettings:
    let
      perInstance = meshServiceDefinition.roles.default.perInstance {
        instanceName = dgxFixtureInstanceName;
        extendSettings = _defaults: resolvedSettings;
        machine = {
          name = dgxFixtureInstanceName;
          roles = [ "default" ];
        };
        roles.default.machines = {
          ${dgxFixtureInstanceName}.settings.mode = "joiner";
          ${dgxFixtureSeedName}.settings.mode = "seed";
        };
      };
    in
    perInstance.nixosModule {
      inherit lib;
      pkgs = pkgs // {
        mesh-llm = meshPackage;
      };
      config = dgxFixtureConfig;
    };
  dgxFixtureModuleMerge = mkDgxFixtureModuleConfig dgxFixtureSettings;
  dgxFixtureModuleConfig =
    assert dgxFixtureModuleMerge._type == "merge";
    builtins.head dgxFixtureModuleMerge.contents;
  directDgxFixtureModuleConfig = import ../modules/mesh-llm/mk-nixos-config.nix {
    inherit lib pkgs;
    config = dgxFixtureConfig;
    instanceName = dgxFixtureInstanceName;
    settings = dgxFixtureSettings;
    joinTokens = [
      {
        name = dgxFixtureInviteName;
        path = dgxFixtureJoinTokenPath;
      }
    ];
    package = meshPackage;
  };
  invalidDgxFixtureModuleMerge = mkDgxFixtureModuleConfig (
    dgxFixtureSettings
    // {
      meshBindInterface = null;
    }
  );
  invalidDgxFixtureModuleConfig =
    assert invalidDgxFixtureModuleMerge._type == "merge";
    builtins.head invalidDgxFixtureModuleMerge.contents;
  invalidDgxBackendModuleMerge = mkDgxFixtureModuleConfig (
    dgxFixtureSettings
    // {
      backendUnit = null;
    }
  );
  invalidDgxBackendModuleConfig =
    assert invalidDgxBackendModuleMerge._type == "merge";
    builtins.head invalidDgxBackendModuleMerge.contents;
  dgxFixtureFailedAssertions = lib.filter (item: !item.assertion) dgxFixtureModuleConfig.assertions;
  dgxFixtureService = dgxFixtureModuleConfig.systemd.services.${dgxFixtureServiceName};
  dgxFixtureExecStart = dgxFixtureService.serviceConfig.ExecStart;
  dgxFixtureUsesExpectedLauncher = lib.hasInfix "mesh-llm-dgx-fixture-interface-launcher" dgxFixtureExecStart;
  dgxFixtureUsesTailscaleInterface =
    dgxFixtureFailedAssertions == [ ]
    && builtins.elem "tailscaled.service" dgxFixtureService.wants
    && builtins.elem "tailscaled.service" dgxFixtureService.after
    && dgxFixtureService.environment.MESH_LLM_BIND_INTERFACE == dgxSparkBindInterface;
  dgxFixtureCoreParity =
    dgxFixtureModuleConfig.systemd.services.${dgxFixtureServiceName}
    == directDgxFixtureModuleConfig.systemd.services.${dgxFixtureServiceName}
    &&
      dgxFixtureModuleConfig.networking.firewall.allowedUDPPorts
      == directDgxFixtureModuleConfig.networking.firewall.allowedUDPPorts;
  dgxFixtureRejectsMissingBinding = lib.any (
    item: !item.assertion && lib.hasInfix "set exactly one" item.message
  ) invalidDgxFixtureModuleConfig.assertions;
  dgxFixtureRejectsMissingBackend = lib.any (
    item: !item.assertion && lib.hasInfix "requires backendUnit" item.message
  ) invalidDgxBackendModuleConfig.assertions;
  researchOnlyFixtureSettings = dgxFixtureSettings // {
    endpointUrl = null;
    backendUnit = null;
    researchMode = "provider";
    researchLayaAddress = "127.0.0.1:7999";
  };
  researchOnlyFixtureAccepted =
    lib.filter (
      item: !item.assertion
    ) (builtins.head (mkDgxFixtureModuleConfig researchOnlyFixtureSettings).contents).assertions == [ ];
  rejectsBackendWithoutEndpoint =
    lib.any (item: !item.assertion && lib.hasInfix "without a local endpoint" item.message)
      (builtins.head
        (mkDgxFixtureModuleConfig (
          researchOnlyFixtureSettings
          // {
            backendUnit = dgxFixtureBackendUnit;
          }
        )).contents
      ).assertions;
  shadowedEndpointModuleMerge = mkDgxFixtureModuleConfig (
    dgxFixtureSettings
    // {
      extraEndpoints."openai-endpoint" = "http://127.0.0.1:13306/v1";
    }
  );
  rejectsPrimaryEndpointShadowing = lib.any (
    item: !item.assertion
  ) (builtins.head shadowedEndpointModuleMerge.contents).assertions;

  meshPackage = pkgs.mesh-llm;
  armMeshPackage = self.inputs.onixpkgs.packages.aarch64-linux.mesh-llm;
  armMeshTarget = "aarch64-unknown-linux-gnu";
  expectedLlamaRevision = "86b94708f22478f900b76ca02e316f4f3418faff";
  armMeshPackageSupported =
    armMeshPackage.releaseTarget == armMeshTarget
    && builtins.elem "aarch64-linux" armMeshPackage.meta.platforms
    && armMeshPackage ? openaiEndpoint;
  unsupportedDarwinExcluded = !(builtins.elem "aarch64-darwin" armMeshPackage.meta.platforms);
in
{
  checks = lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
    mesh-llm-sidecars =
      pkgs.runCommand "mesh-llm-sidecars" { nativeBuildInputs = [ pkgs.coreutils ]; }
        ''
          test -x ${meshPackage}/bin/mesh-llm
          test -x ${meshPackage}/bin/openai-endpoint
          test -f ${meshPackage}/share/mesh-llm/plugins/openai-endpoint/plugin.toml
          test ${lib.escapeShellArg meshPackage.llamaRevision} = ${lib.escapeShellArg expectedLlamaRevision}
          ${meshPackage}/bin/mesh-llm --help > "$TMPDIR/help"
          grep -F -- '--join-file <PATH>' "$TMPDIR/help"
          test -x ${dgxFixtureExecStart}
          grep -F -- '--join-file "$credentials_directory"/${dgxFixtureInviteName}' ${dgxFixtureExecStart}
          grep -F 'CREDENTIALS_DIRECTORY' ${dgxFixtureExecStart}

          ${lib.optionalString (!armMeshPackageSupported) ''
            echo "Mesh-LLM must select the pinned ARM64 Linux release and source-built plugin" >&2
            exit 1
          ''}
          ${lib.optionalString (!unsupportedDarwinExcluded) ''
            echo "Mesh-LLM must reject unsupported ARM64 Darwin packaging" >&2
            exit 1
          ''}
          ${lib.optionalString (!dgxFixtureUsesExpectedLauncher) ''
            echo "DGX Spark Mesh-LLM did not select its interface launcher" >&2
            exit 1
          ''}
          ${lib.optionalString (!dgxFixtureUsesTailscaleInterface) ''
            echo "DGX Spark Mesh-LLM interface fixture failed" >&2
            exit 1
          ''}
          ${lib.optionalString (!dgxFixtureCoreParity) ''
            echo "Mesh-LLM Clan and plain NixOS cores diverged" >&2
            exit 1
          ''}
          ${lib.optionalString (!dgxFixtureRejectsMissingBinding) ''
            echo "Mesh-LLM accepted a fixture without a private bind target" >&2
            exit 1
          ''}
          ${lib.optionalString (!dgxFixtureRejectsMissingBackend) ''
            echo "Mesh-LLM accepted an unowned loopback backend" >&2
            exit 1
          ''}
          ${lib.optionalString (!researchOnlyFixtureAccepted) ''
            echo "Mesh-LLM rejected a research-only node without a local endpoint" >&2
            exit 1
          ''}
          ${lib.optionalString (!rejectsBackendWithoutEndpoint) ''
            echo "Mesh-LLM accepted a backend unit on a node without a local endpoint" >&2
            exit 1
          ''}
          ${lib.optionalString (!rejectsPrimaryEndpointShadowing) ''
            echo "Mesh-LLM accepted an extra endpoint that replaces its primary backend" >&2
            exit 1
          ''}

          ${lib.optionalString (!(lib.all usesDedicatedUser meshNodes)) ''
            echo "Mesh-LLM services must use the dedicated unprivileged user" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all hasPrivateLaunchFlags meshNodes)) ''
            echo "Mesh-LLM launch commands must enforce private headless discovery" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all hasPluginAwareProxyActivation meshNodes)) ''
            echo "Mesh-LLM v0.72.2 sidecars must activate the plugin-aware proxy with a bounded CPU model" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all deniesHostDevices meshNodes)) ''
            echo "Mesh-LLM sidecars must not receive host GPU devices" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all ordersAfterBackend meshNodes)) ''
            echo "Mesh-LLM sidecars must start after their local inference backends" >&2
            exit 1
          ''}
          ${lib.optionalString aspen2KeepsRetiredQwen ''
            echo "Aspen2 must not keep its retired Qwen backend or token generator" >&2
            exit 1
          ''}
          ${lib.concatMapStrings (node: ''
            if ! grep -Fq 'name = "openai-endpoint"' ${meshConfigFile node}; then
              echo "${node.label} Mesh-LLM must advertise its local OpenAI endpoint" >&2
              exit 1
            fi
          '') inferenceNodes}
          if grep -Fq 'name = "openai-endpoint"' ${meshConfigFile aspen2Node}; then
            echo "Aspen2 Mesh-LLM must not advertise an OpenAI endpoint without a backend" >&2
            exit 1
          fi
          if ! grep -Fq 'name = "research"' ${meshConfigFile aspen2Node}; then
            echo "Aspen2 Mesh-LLM must keep its research provider" >&2
            exit 1
          fi
          ${lib.optionalString (!(lib.all loadsInvitesInOrder joinerNodes)) ''
            echo "Mesh-LLM joiners must load an invite for every other node, joiners first and the seed last" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all joinsInvitesInOrder joinerNodes)) ''
            echo "Mesh-LLM joiners must pass each invite as a systemd credential path, in the same order" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all hasInviteGenerator joinerNodes)) ''
            echo "Mesh-LLM joiners must share one invite generator that covers every node" >&2
            exit 1
          ''}
          ${lib.optionalString (lib.any hasRetiredJoinGenerator meshNodes) ''
            echo "The single-seed join-token generator must be retired" >&2
            exit 1
          ''}
          ${lib.optionalString (aspen1Node.config.clan.core.vars.generators ? ${invitesGeneratorName}) ''
            echo "Aspen1 seed must not require invites" >&2
            exit 1
          ''}
          ${lib.optionalString (lib.hasInfix "--join-file" aspen1Node.command) ''
            echo "Aspen1 seed must not receive invite files" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all tcpIsPrivate meshNodes)) ''
            echo "Mesh-LLM HTTP ports must remain absent from global firewall allowances" >&2
            exit 1
          ''}
          ${lib.optionalString (!(lib.all udpIsOpen meshNodes)) ''
            echo "Selected Mesh-LLM nodes must open the private mesh UDP port" >&2
            exit 1
          ''}

          if ${meshPackage}/bin/mesh-llm --join-file "$TMPDIR/missing-token" serve --headless >"$TMPDIR/missing.out" 2>"$TMPDIR/missing.err"; then
            echo "Mesh-LLM accepted a missing join credential file" >&2
            exit 1
          fi
          grep -F "failed to read join token file" "$TMPDIR/missing.err"

          : > "$TMPDIR/empty-token"
          if ${meshPackage}/bin/mesh-llm --join-file "$TMPDIR/empty-token" serve --headless >"$TMPDIR/empty.out" 2>"$TMPDIR/empty.err"; then
            echo "Mesh-LLM accepted an empty join credential file" >&2
            exit 1
          fi
          grep -F "file contains no token" "$TMPDIR/empty.err"

          printf '%s\n%s\n' first second > "$TMPDIR/multiline-token"
          if ${meshPackage}/bin/mesh-llm --join-file "$TMPDIR/multiline-token" serve --headless >"$TMPDIR/multiline.out" 2>"$TMPDIR/multiline.err"; then
            echo "Mesh-LLM accepted a multiline join credential file" >&2
            exit 1
          fi
          grep -F "token contains whitespace" "$TMPDIR/multiline.err"
          if grep -F first "$TMPDIR/multiline.err"; then
            echo "Mesh-LLM logged join credential contents" >&2
            exit 1
          fi

          printf 'token\n\n' > "$TMPDIR/extra-newline-token"
          if ${meshPackage}/bin/mesh-llm --join-file "$TMPDIR/extra-newline-token" serve --headless >"$TMPDIR/extra-newline.out" 2>"$TMPDIR/extra-newline.err"; then
            echo "Mesh-LLM accepted extra credential lines" >&2
            exit 1
          fi
          grep -F "token contains whitespace" "$TMPDIR/extra-newline.err"

          touch "$out"
        '';
  };
}
