# Names, policy and public material shared by the molten-raft-cohort guest
# tag, the molten-raft-cohort-host tag and their clan vars generators.
# See docs/molten-raft-cohort.md.
{ lib, self }:
let
  policy = builtins.fromJSON (builtins.readFile ../../inventory/tags/molten-raft-cohort.json);
  network = builtins.fromJSON (builtins.readFile ../../inventory/tags/cloud-hypervisor-host.json);

  # Public clan vars, read the way modules/swarm-news/lib.nix reads them.
  # Null until `clan vars generate` has produced the file.
  readValue =
    path: if builtins.pathExists path then lib.removeSuffix "\n" (builtins.readFile path) else null;
  machineVar =
    machine: generator: file:
    readValue "${self}/vars/per-machine/${machine}/${generator}/${file}/value";
  sharedVar = generator: file: readValue "${self}/vars/shared/${generator}/${file}/value";
  entry = text: if text == null then null else builtins.fromJSON text;

  socket = address: port: "${address}:${toString port}";
in
rec {
  inherit policy network;
  inherit (policy) controller approvalHost;
  hostNames = lib.attrNames policy.hosts;
  guestNames = lib.attrNames policy.guests;
  guestsOf = host: lib.filter (name: policy.guests.${name}.host == host) guestNames;
  vmSubnetOf = host: "${network.hosts.${host}.vmPrefix}.0/24";
  vmSubnets = map vmSubnetOf hostNames;
  controllerAddress = network.hosts.${controller}.lanAddress;

  # The voters the coordination service is lowered for (`activeCohort`).
  activeMembers = policy.cohorts.${policy.activeCohort};

  nodeGenerator = "molten-cohort-node";
  operatorGenerator = "molten-cohort-operator";
  clientGenerator = "molten-cohort-client";
  # The operator's never-deployed keys: clan secrets (sops/secrets/<name>)
  # encrypted to the operator only, with public halves committed under
  # modules/molten-cohort/keys/ (generate-operator-keys.sh).
  approvalSecret = "aspen-production-approval-operator-key";
  sourceSignerSecret = "molten-source-signer-key";
  sourceSignerPublicKeyFile = "modules/molten-cohort/keys/molten-source-signer.pub";
  operatorUser = "brittonr";
  selfPath = "${self}";

  nodeIdOf = guest: "node:${guest}";

  # The molten.live-cohort.v1 member sockets (Aspen recipe/cohort.rs), in
  # cohort order.
  cohortMembers = map (
    name:
    let
      inherit (policy.guests.${name}) address;
    in
    {
      inherit name;
      node_id = nodeIdOf name;
      endpoint = socket address policy.ports.public;
      peer_addr = socket address policy.ports.peer;
      client_bind_addr = socket address policy.ports.client;
    }
  ) activeMembers;
  endpoints = map (member: member.endpoint) cohortMembers;

  # Every public key the active cohort needs, or null for each one not
  # generated yet.
  publicEntries = {
    operator = entry (sharedVar operatorGenerator "operator.entry.json");
    client = entry (machineVar controller clientGenerator "client.entry.json");
    nodes = lib.genAttrs activeMembers (name: {
      probe = entry (machineVar name nodeGenerator "probe.entry.json");
      transport = entry (machineVar name nodeGenerator "transport.entry.json");
    });
  };

  missingPublicEntries =
    lib.optional (publicEntries.operator == null) "${operatorGenerator}/operator.entry.json"
    ++ lib.optional (publicEntries.client == null) "${controller}/${clientGenerator}/client.entry.json"
    ++ lib.concatMap (
      name:
      lib.concatMap
        (
          slot:
          lib.optional (
            publicEntries.nodes.${name}.${slot} == null
          ) "${name}/${nodeGenerator}/${slot}.entry.json"
        )
        [
          "probe"
          "transport"
        ]
    ) activeMembers;

  # onixos.live-public-keys.v1 (Aspen recipe/cohort/published.rs). Only
  # meaningful once missingPublicEntries is empty.
  publicKeysManifest = {
    schema = "onixos.live-public-keys.v1";
    algorithm = "ed25519";
    shared = {
      "operator.key" = publicEntries.operator;
      "client.key" = publicEntries.client;
    };
    nodes = lib.genAttrs activeMembers (name: {
      "probe.key" = publicEntries.nodes.${name}.probe;
      "transport.key" = publicEntries.nodes.${name}.transport;
    });
  };

  # Nix signing-key public half (`name:base64`) the source-trust file pins.
  sourceSignerPublicKey = readValue "${self}/${sourceSignerPublicKeyFile}";

  # The operator's age keys: the only recipients the approval host's
  # never-deployed secrets may have (host-generators.nix).
  operatorAgeKeys = map (key: key.publickey) (
    lib.filter (key: key.type == "age") (
      builtins.fromJSON (builtins.readFile "${self}/sops/users/${operatorUser}/key.json")
    )
  );
}
