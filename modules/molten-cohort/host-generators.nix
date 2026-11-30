# Cohort key material on the physical hosts (docs/molten-raft-cohort.md):
#
#   molten-cohort-client  clan vars generator on the controller: the campaign
#                         client.key (deployed to the controller) and its
#                         public entry
#
# The operator's two never-deployed keys are clan secrets, not vars, so that
# their recipients can be narrowed without touching any machine's default sops
# groups: `aspen-production-approval-operator-key` and `molten-source-signer-key`
# under sops/secrets/, created by modules/molten-cohort/generate-operator-keys.sh
# with `clan secrets set … --user brittonr`. Their public halves are committed
# under modules/molten-cohort/keys/. On the approval host an eval-time guard
# fails if either secret names any recipient but the operator's age keys.
cohort:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  hostname = config.networking.hostName;
  keygen = import ./keygen.nix pkgs;
  public.secret = false;

  linksOf =
    dir: kind:
    if builtins.pathExists "${dir}/${kind}" then
      lib.attrNames (builtins.readDir "${dir}/${kind}")
    else
      [ ];
  operatorOnly =
    secret:
    let
      dir = "${cohort.selfPath}/sops/secrets/${secret}";
      present = builtins.pathExists "${dir}/secret";
      inherit ((builtins.fromJSON (builtins.readFile "${dir}/secret"))) sops;
      age = map (entry: entry.recipient) (sops.age or [ ]);
      otherBackends = lib.filter (backend: (sops.${backend} or [ ]) != [ ]) [
        "pgp"
        "kms"
        "gcp_kms"
        "azure_kv"
        "hc_vault"
      ];
      strangers = lib.subtractLists cohort.operatorAgeKeys age;
      foreignLinks =
        map (name: "machines/${name}") (linksOf dir "machines")
        ++ map (name: "groups/${name}") (linksOf dir "groups")
        ++ map (name: "users/${name}") (lib.subtractLists [ cohort.operatorUser ] (linksOf dir "users"));
    in
    {
      assertion =
        !present || (age != [ ] && strangers == [ ] && otherBackends == [ ] && foreignLinks == [ ]);
      message = ''
        sops/secrets/${secret} must be encrypted only to ${cohort.operatorUser}'s age keys
        (sops/users/${cohort.operatorUser}/key.json): found age recipients not of that user
        [${lib.concatStringsSep " " strangers}], other backends [${lib.concatStringsSep " " otherBackends}]
        and links [${lib.concatStringsSep " " foreignLinks}]. Recreate it with
        modules/molten-cohort/generate-operator-keys.sh.
      '';
    };
in
{
  config = lib.mkMerge [
    (lib.mkIf (hostname == cohort.controller) {
      clan.core.vars.generators.${cohort.clientGenerator} = {
        files = {
          "client.key" = { };
          "client.entry.json" = public;
        };
        script = ''
          ${keygen} --secret "$out/client.key" --entry "$out/client.entry.json"
        '';
      };
    })

    (lib.mkIf (hostname == cohort.approvalHost) {
      assertions = map operatorOnly [
        cohort.approvalSecret
        cohort.sourceSignerSecret
      ];
    })
  ];
}
