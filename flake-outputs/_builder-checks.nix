# Verify that farm workers cannot recurse, clients use authenticated ingress,
# and independent SSH builders retain their existing reachability boundaries.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  plugins = self.packages.x86_64-linux.wasm-plugins;
  wasm = import ../lib/wasm.nix { inherit plugins; };
  aspen3Name = "aspen3";
  leviathanHostName = "leviathan.cymric-daggertooth.ts.net";
  leviathanBuildSystem = "x86_64-linux";
  leviathanTargetSystem = "aarch64-linux";
  leviathanSshUser = "brittonr";

  allMachines = self.lib.machines.definitions;
  invalidBuilderTargetEvaluation = builtins.tryEval (
    builtins.deepSeq (wasm.evalNickelFile ../inventory/tags/fixtures/invalid-builder-target-empty-ssh-host.ncl) true
  );
  fractionalMaxJobsEvaluation = builtins.tryEval (
    builtins.deepSeq (wasm.evalNickelFile ../inventory/tags/fixtures/invalid-builder-target-fractional-max-jobs.ncl) true
  );
  fractionalSpeedFactor =
    (wasm.evalNickelFile ../inventory/tags/fixtures/valid-builder-target-fractional-speed-factor.ncl)
    .targets;
  farmWorkers = [
    "aspen1"
    "aspen2"
  ];
  farmClients = [
    "bonsai"
    "aspen3"
    "britton-desktop"
  ];

  # Machines with the remote-builders tag.
  builderMachines = lib.filterAttrs (
    _: m: builtins.elem "remote-builders" (m.tags or [ ])
  ) allMachines;

  # For each machine, get its evaluated nix.buildMachines entries.
  builderListsJSON = pkgs.writeText "builder-lists.json" (
    builtins.toJSON (
      lib.mapAttrs (
        name: _:
        let
          cfg = self.nixosConfigurations.${name}.config;
          builders = cfg.nix.buildMachines;
          machine = allMachines.${name};
          isFarmWorker = cfg.services.nix-grpc-daemon.enable or false;
        in
        {
          hostname = cfg.networking.hostName;
          lan = machine.addresses.lan or null;
          inherit isFarmWorker;
          distributedBuilds = cfg.nix.distributedBuilds;
          aspenKnownHost = cfg.programs.ssh.knownHosts.aspen1 or null;
          builderHosts = map (m: m.hostName) builders;
          leviathanKnownHost = cfg.programs.ssh.knownHosts.leviathan or null;
          macProKnownHost = cfg.programs.ssh.knownHosts.britton-mac-pro or null;
          builders = map (m: {
            inherit (m)
              hostName
              protocol
              sshKey
              sshUser
              supportedFeatures
              systems
              ;
          }) builders;
        }
        // lib.optionalAttrs isFarmWorker {
          worker = {
            inherit (cfg.services.nix-grpc-daemon)
              listen
              accessRules
              anonymousRole
              trustedProxies
              ;
            publicPorts = cfg.networking.firewall.allowedTCPPorts;
            cacheUrl = cfg.services.nix-grpc-daemon.niks3.cacheUrl;
            pushFlags = cfg.services.nix-grpc-daemon.niks3.pushFlags;
            signingKeys = cfg.services.nix-grpc-daemon.niks3.publicKeys;
            queueActivation = cfg.systemd.sockets.niks3-auto-upload.wantedBy;
            queueGuard = cfg.systemd.services.niks3-auto-upload.unitConfig.ConditionPathExists;
          };
        }
        // lib.optionalAttrs (lib.elem name farmClients) {
          client = {
            tmpfiles = lib.filterAttrs (
              ruleName: _: lib.hasPrefix "10-nix-farm-" ruleName
            ) cfg.systemd.tmpfiles.settings;
            daemonRequires = cfg.systemd.services.nix-daemon.requires;
            daemonAfter = cfg.systemd.services.nix-daemon.after;
            validation = cfg.clan.core.vars.generators.nix-build-farm-client.validation;
            credentials = lib.mapAttrs (_: file: {
              inherit (file)
                path
                owner
                group
                mode
                secret
                deploy
                restartUnits
                ;
            }) cfg.clan.core.vars.generators.nix-build-farm-client.files;
          };
        }
      ) builderMachines
    )
  );
in
{
  builder-no-self = pkgs.runCommand "builder-no-self-check" { } ''
        # r[verify onix.build_farm.topology]
        # r[verify onix.build_farm.authentication]
        # r[verify onix.build_farm.publication]
        # r[verify onix.remote_builder.routing.invalid]
        ${lib.optionalString invalidBuilderTargetEvaluation.success ''
          echo "the empty builder SSH host fixture passed its Nickel contract" >&2
          exit 1
        ''}
        ${lib.optionalString fractionalMaxJobsEvaluation.success ''
          echo "the fractional builder maxJobs fixture passed its Nickel contract" >&2
          exit 1
        ''}
        ${lib.optionalString
          (
            fractionalSpeedFactor != [
              {
                name = "aspen1";
                speedFactor = 1.5;
                systems = [ "x86_64-linux" ];
                sshUser = "root";
                sshHost = "aspen1";
                maxJobs = 2;
                supportedFeatures = [ "big-parallel" ];
              }
            ]
          )
          ''
            echo "the valid fractional builder speedFactor fixture changed unexpectedly" >&2
            exit 1
          ''
        }


        ${pkgs.python3}/bin/python3 << 'PYEOF'
    import json, os, re, sys, tempfile
    from urllib.parse import parse_qs, urlsplit

    with open("${builderListsJSON}") as f:
        machines = json.load(f)

    aspen3_name = "${aspen3Name}"
    leviathan_host = "${leviathanHostName}"
    leviathan_build_system = "${leviathanBuildSystem}"
    leviathan_target_system = "${leviathanTargetSystem}"
    leviathan_ssh_user = "${leviathanSshUser}"
    farm_workers = set(json.loads('${builtins.toJSON farmWorkers}'))
    farm_clients = set(json.loads('${builtins.toJSON farmClients}'))
    mac_pro_consumers = {"britton-desktop", "aspen3", "bonsai", "britton-fw"}
    mac_pro_host = "100.106.23.67"

    # Linux Nix 2.36 openSlotLock uses escapeUri(renderedUri) + '-' + slot.
    # Reserve all 20 uint64 digits, not just today's maxJobs; exercise actual
    # filename creation as well as the bound without reading any credentials.
    lock_directory = tempfile.TemporaryDirectory()
    errors = []
    for name, info in machines.items():
        hostname = info["hostname"]
        lan = info.get("lan")
        builders = info["builders"]
        hosts = [
            urlsplit(builder["hostName"]).hostname
            if "://" in builder["hostName"] else builder["hostName"]
            for builder in builders
        ]
        print(f"{name} ({hostname}): {len(hosts)} builders -> {hosts}")

        self_hosts = {name, hostname}
        if lan:
            self_hosts.add(lan)
        overlap = sorted(self_hosts.intersection(hosts))
        if overlap:
            errors.append(f"{name}: includes itself as remote builder via {overlap}")

        grpc_builders = [
            builder for builder in builders
            if builder["hostName"].startswith("grpc://")
        ]
        if info["isFarmWorker"] != (name in farm_workers):
            errors.append(f"{name}: unexpected farm worker admission")
        if name in farm_workers:
            if builders or info["distributedBuilds"]:
                errors.append(f"{name}: farm worker can recursively dispatch remote builds")
            worker = info["worker"]
            if worker["anonymousRole"] is not None:
                errors.append(f"{name}: anonymous farm access is enabled")
            expected_identities = (
                {f"ci-{client}" for client in farm_clients}
                | {f"worker-{worker}" for worker in farm_workers}
                | {"lb-aspen1"}
            )
            actual_identities = {rule["cn"] for rule in worker["accessRules"]}
            if actual_identities != expected_identities:
                errors.append(f"{name}: farm identity authorization differs from admission")
            if worker["trustedProxies"] != ["lb-aspen1"]:
                errors.append(f"{name}: forwarded identity trusted from an unexpected proxy")
            if 50052 in worker["publicPorts"]:
                errors.append(f"{name}: worker RPC port is exposed beyond the Tailnet firewall")
            if worker["listen"].startswith(("0.0.0.0:", "[::]:")):
                errors.append(f"{name}: worker listener is not bound to its private address")
            if worker["cacheUrl"] != "http://100.100.103.95:39400" or not worker["signingKeys"]:
                errors.append(f"{name}: farm output cache is missing its admitted endpoint or trust")
            push_flags = worker["pushFlags"]
            for flag in ("--parallel-pushes", "--max-concurrent-uploads"):
                if flag not in push_flags or push_flags[push_flags.index(flag) + 1:][:1] != ["1"]:
                    errors.append(f"{name}: {flag} does not bound farm publication")
            if worker["queueActivation"] or worker["queueGuard"] != "/run/niks3-maintenance-window":
                errors.append(f"{name}: farm activation bypasses maintenance queue admission")
        if name in farm_clients:
            if len(grpc_builders) != 1:
                errors.append(f"{name}: expected one admitted Linux farm route")
            for builder in grpc_builders:
                client = info["client"]
                uri = urlsplit(builder["hostName"])
                query = parse_qs(uri.query, keep_blank_values=True, strict_parsing=True)
                if uri.hostname != "aspen1.local" or uri.port != 50051:
                    errors.append(f"{name}: farm route bypasses admitted ingress")
                if builder["protocol"] is not None or builder["systems"] != ["x86_64-linux"]:
                    errors.append(f"{name}: farm route advertises an unadmitted transport or system")
                if query.get("system") != ["x86_64-linux"] or set(query) != {
                    "system", "ca-cert", "client-cert", "client-key"
                }:
                    errors.append(f"{name}: farm route changes its system or explicit TLS parameters")
                lock_name = builder["hostName"].replace("/", "_") + "-18446744073709551615"
                if len(lock_name.encode()) > 255:
                    errors.append(f"{name}: farm current-load lock exceeds Linux NAME_MAX")
                else:
                    with open(os.path.join(lock_directory.name, lock_name), "w"):
                        pass
                groups = client["tmpfiles"]
                if set(groups) != {"10-nix-farm-nix-build-farm"}:
                    errors.append(f"{name}: expected one isolated farm credential alias group")
                rules = groups.get("10-nix-farm-nix-build-farm", {})
                credential_directory = None
                for parameter, leaf, source in (
                    ("ca-cert", "ca", "ca-cert"),
                    ("client-cert", "cert", "cert"),
                    ("client-key", "key", "key"),
                ):
                    values = query.get(parameter, [])
                    if len(values) != 1 or not re.fullmatch(r"/run/nix-farm/[0-9a-f]{16}/" + leaf, values[0]):
                        errors.append(f"{name}: farm route lacks a bounded runtime {parameter} alias")
                        continue
                    directory = os.path.dirname(values[0])
                    if credential_directory is not None and credential_directory != directory:
                        errors.append(f"{name}: TLS aliases do not share their private farm directory")
                    credential_directory = directory
                    credential = client["credentials"][source]
                    expected_source = f"/run/secrets/vars/per-machine/{name}/nix-build-farm-client/{source}"
                    if credential["path"] != expected_source:
                        errors.append(f"{name}: {parameter} no longer uses the admitted Clan credential")
                    if any(credential[key] != value for key, value in {
                        "owner": "root", "group": "root", "mode": "0400", "secret": True,
                        "deploy": True, "restartUnits": ["nix-daemon.service"],
                    }.items()):
                        errors.append(f"{name}: {parameter} credential security or rotation changed")
                    alias = rules.get(values[0], {})
                    if set(alias) != {"L+"} or any(alias.get("L+", {}).get(key) != value for key, value in {
                        "user": "root", "group": "root", "argument": expected_source,
                    }.items()):
                        errors.append(f"{name}: {parameter} alias is not a root-owned link to its exact credential")
                if credential_directory is not None:
                    if set(rules) != {"/run/nix-farm", credential_directory} | {
                        f"{credential_directory}/{leaf}" for leaf in ("ca", "cert", "key")
                    }:
                        errors.append(f"{name}: unexpected farm credential runtime paths")
                    for directory in ("/run/nix-farm", credential_directory):
                        rule = rules.get(directory, {})
                        if set(rule) != {"d"} or any(rule.get("d", {}).get(key) != value for key, value in {
                            "mode": "0700", "user": "root", "group": "root",
                        }.items()):
                            errors.append(f"{name}: farm credential directory is not root-only")
                validation = client["validation"]
                if validation.get("commonName") != f"ci-{name}" or validation.get("usage") != "clientAuth":
                    errors.append(f"{name}: farm certificate changes its admitted client identity or purpose")
                if any("systemd-tmpfiles-setup.service" not in client[key] for key in ("daemonRequires", "daemonAfter")):
                    errors.append(f"{name}: nix-daemon can start before TLS aliases exist")
                if any(
                    host in hosts
                    for host in ("10.10.10.1", "100.100.103.95")
                ):
                    errors.append(f"{name}: client bypasses farm scheduling through an old worker route")
        elif grpc_builders:
            errors.append(f"{name}: unadmitted farm client route")

        aspen_known_host = info.get("aspenKnownHost")
        if not aspen_known_host or "aspen1.local" not in aspen_known_host.get("hostNames", []):
            errors.append(f"{name}: farm cutover lost Aspen1's SSH deployment host-key binding")

        if "192.168.1.60" in hosts:
            errors.append(
                f"{name}: includes britton-air 192.168.1.60 despite empty allowedConsumers"
            )

        for builder in info["builders"]:
            if builder["hostName"] == "192.168.1.60":
                systems = builder.get("systems", [])
                if "aarch64-linux" in systems:
                    errors.append(
                        f"{name}: advertises nested aarch64-linux through britton-air Darwin endpoint"
                    )

        if name == aspen3_name:
            leviathan_builders = [
                builder
                for builder in info["builders"]
                if builder["hostName"] == leviathan_host
            ]
            if len(leviathan_builders) != 1:
                errors.append(
                    f"positive: {name} must have exactly one Leviathan cross builder"
                )
            else:
                builder = leviathan_builders[0]
                systems = builder.get("systems", [])
                if systems != [leviathan_build_system]:
                    errors.append(
                        f"positive: Leviathan must use build platform {leviathan_build_system}, got {systems}"
                    )
                if leviathan_target_system in systems:
                    errors.append(
                        f"negative: Leviathan must not advertise native {leviathan_target_system}"
                    )
                if builder.get("protocol") != "ssh-ng":
                    errors.append("positive: Leviathan must use the ssh-ng protocol")
                if builder.get("sshUser") != leviathan_ssh_user:
                    errors.append(
                        f"positive: Leviathan must use SSH user {leviathan_ssh_user}"
                    )
                if not builder.get("sshKey"):
                    errors.append("negative: Leviathan must not omit its SSH key")

            known_host = info.get("leviathanKnownHost")
            if known_host is None:
                errors.append("negative: aspen3 must not omit the Leviathan host key")
            else:
                if leviathan_host not in known_host.get("hostNames", []):
                    errors.append(
                        "positive: the Leviathan known-host entry must cover its builder hostname"
                    )
                if not known_host.get("publicKey", "").startswith("ssh-ed25519 "):
                    errors.append(
                        "negative: the Leviathan known-host entry must contain an Ed25519 key"
                    )

        # r[verify onix.britton-mac-pro.remote-builder-target]
        mac_pro_builders = [
            builder
            for builder in info["builders"]
            if builder["hostName"] == mac_pro_host
        ]
        if name in mac_pro_consumers:
            if len(mac_pro_builders) != 1:
                errors.append(
                    f"positive: {name} must have exactly one britton-mac-pro aarch64 builder"
                )
            else:
                builder = mac_pro_builders[0]
                if builder.get("systems") != ["aarch64-linux"]:
                    errors.append(
                        f"positive: {name} britton-mac-pro builder must advertise ['aarch64-linux']"
                    )
                if builder.get("protocol") != "ssh-ng":
                    errors.append(f"positive: {name} britton-mac-pro builder must use ssh-ng")
                if builder.get("sshUser") != "nix-builder":
                    errors.append(f"positive: {name} britton-mac-pro builder must use sshUser nix-builder")
                if not builder.get("sshKey"):
                    errors.append(f"negative: {name} britton-mac-pro builder must not omit sshKey")
            mac_known = info.get("macProKnownHost")
            if mac_known is None or mac_pro_host not in mac_known.get("hostNames", []):
                errors.append(f"positive: {name} must pin britton-mac-pro knownHosts for {mac_pro_host}")
            elif not mac_known.get("publicKey", "").startswith("ssh-ed25519 "):
                errors.append(f"negative: {name} britton-mac-pro knownHosts must contain an Ed25519 key")
        elif mac_pro_builders:
            errors.append(f"negative: {name} must not route to britton-mac-pro")

    if errors:
        for e in errors:
            print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)

    print(f"OK: {len(machines)} machines verified, builder reachability guards passed")
    PYEOF
        touch $out
  '';
}
